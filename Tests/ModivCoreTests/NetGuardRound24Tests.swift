import Foundation
import XCTest
@testable import ModivBrokers
@testable import ModivCore

final class NetGuardRound24Tests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("modiv-netguard-r24-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempRoot {
            // Ensure any chmod 000 test directories are restored before removal
            if let enumerator = FileManager.default.enumerator(at: tempRoot, includingPropertiesForKeys: nil) {
                for case let url as URL in enumerator {
                    try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
                }
            }
            try? FileManager.default.removeItem(at: tempRoot)
        }
    }

    // MARK: - 1. Real Code-Sign Verification (SecStaticCodeCheckValidity)

    func testEvaluateBinaryTrustRejectsAdHocSpoofedComAppleIdentifier() throws {
        // Copy a real Mach-O binary into temp dir and ad-hoc sign it with a spoofed com.apple.* identifier
        let copiedBinary = tempRoot.appendingPathComponent("spoofed_apple_tool")
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "/usr/bin/true"), to: copiedBinary)

        let signResult = NetGuardBroker.defaultCommandRunner(
            executable: "/usr/bin/codesign",
            arguments: ["--force", "--sign", "-", "--identifier", "com.apple.spoofed.agent", copiedBinary.path],
            timeout: 5.0
        )
        XCTAssertEqual(signResult.exitCode, 0, "codesign ad-hoc signing should succeed: \(signResult.stderr)")

        let trust = NetGuardBroker.evaluateBinaryTrust(path: copiedBinary.path)
        XCTAssertNotEqual(trust, .appleSigned, "Ad-hoc signed binary with com.apple.* identifier must NEVER be trusted as Apple-signed")
        XCTAssertEqual(trust, .adHocSigned)
    }

    func testEvaluateBinaryTrustDistinguishesAppleTamperedUnsignedAndMissing() throws {
        // 1. Genuine Apple system binary
        XCTAssertEqual(NetGuardBroker.evaluateBinaryTrust(path: "/usr/bin/true"), .appleSigned)

        // 2. Missing binary
        let missingPath = tempRoot.appendingPathComponent("does_not_exist").path
        XCTAssertEqual(NetGuardBroker.evaluateBinaryTrust(path: missingPath), .missingBinary)

        // 3. Unsigned binary (remove signature from copied binary)
        let unsignedBinary = tempRoot.appendingPathComponent("unsigned_tool")
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "/usr/bin/true"), to: unsignedBinary)
        let stripRes = NetGuardBroker.defaultCommandRunner(
            executable: "/usr/bin/codesign",
            arguments: ["--remove-signature", unsignedBinary.path],
            timeout: 5.0
        )
        XCTAssertEqual(stripRes.exitCode, 0, "codesign --remove-signature failed: \(stripRes.stderr)")
        XCTAssertEqual(NetGuardBroker.evaluateBinaryTrust(path: unsignedBinary.path), .unsignedWarning)

        // 4. Tampered binary (ad-hoc sign then mutate bytes inside the file)
        let tamperedBinary = tempRoot.appendingPathComponent("tampered_tool")
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "/usr/bin/true"), to: tamperedBinary)
        let signRes = NetGuardBroker.defaultCommandRunner(
            executable: "/usr/bin/codesign",
            arguments: ["--force", "--sign", "-", tamperedBinary.path],
            timeout: 5.0
        )
        XCTAssertEqual(signRes.exitCode, 0)
        // Corrupt signed bytes in the first slice only (x86_64 in a universal file, not this Mac's native slice)
        var data = try Data(contentsOf: tamperedBinary)
        XCTAssertGreaterThan(data.count, 1024)
        let isUniversal = Array(data.prefix(4)) == [0xCA, 0xFE, 0xBA, 0xBE]
        let sliceStart = isUniversal ? data[16..<20].reduce(0) { $0 << 8 | Int($1) } : 0
        let offset = sliceStart + 2048
        XCTAssertGreaterThan(data.count, offset + 16)
        for i in 0..<16 {
            data[offset + i] ^= 0xFF
        }
        try data.write(to: tamperedBinary)

        let tamperedTrust = NetGuardBroker.evaluateBinaryTrust(path: tamperedBinary.path)
        XCTAssertEqual(tamperedTrust, .tampered, "Modified signed binary must be detected as .tampered")
    }

    // MARK: - 2. Interpreter & Script Detection

    func testInterpreterScriptDetectionForShPythonOsascriptAndEnv() throws {
        let existingScript = tempRoot.appendingPathComponent("backup.sh")
        try "#!/bin/sh\necho ok\n".write(to: existingScript, atomically: true, encoding: .utf8)

        let shInfo = NetGuardLogic.detectInterpreterScript(
            executablePath: "/bin/sh",
            programArguments: ["/bin/sh", existingScript.path]
        )
        XCTAssertEqual(shInfo?.interpreterName, "sh")
        XCTAssertEqual(shInfo?.scriptPath, existingScript.path)
        XCTAssertEqual(shInfo?.status, .scriptPresent)

        let pyMissing = NetGuardLogic.detectInterpreterScript(
            executablePath: "/usr/bin/python3",
            programArguments: ["/usr/bin/python3", "-u", "/nonexistent/agent.py"]
        )
        XCTAssertEqual(pyMissing?.interpreterName, "python3")
        XCTAssertEqual(pyMissing?.scriptPath, "/nonexistent/agent.py")
        XCTAssertEqual(pyMissing?.status, .scriptMissing)

        let pyModule = NetGuardLogic.detectInterpreterScript(
            executablePath: "/usr/bin/python3",
            programArguments: ["/usr/bin/python3", "-m", "http.server", "8000"]
        )
        XCTAssertNil(pyModule?.scriptPath)
        XCTAssertEqual(pyModule?.status, .unknownTarget)

        let loginShell = NetGuardLogic.detectInterpreterScript(
            executablePath: "/bin/zsh",
            programArguments: ["/bin/zsh", "-l", existingScript.path]
        )
        XCTAssertEqual(loginShell?.scriptPath, existingScript.path)

        let combinedInline = NetGuardLogic.detectInterpreterScript(
            executablePath: "/bin/zsh",
            programArguments: ["/bin/zsh", "-lc", "echo hi; date"]
        )
        XCTAssertNil(combinedInline?.scriptPath)
        XCTAssertEqual(combinedInline?.status, .inlineCommand)

        let osaInline = NetGuardLogic.detectInterpreterScript(
            executablePath: "/usr/bin/osascript",
            programArguments: ["/usr/bin/osascript", "-e", "do shell script \"id\""]
        )
        XCTAssertEqual(osaInline?.interpreterName, "osascript")
        XCTAssertNil(osaInline?.scriptPath)
        XCTAssertEqual(osaInline?.status, .inlineCommand)

        let envWrapped = NetGuardLogic.detectInterpreterScript(
            executablePath: "/usr/bin/env",
            programArguments: ["/usr/bin/env", "python3", existingScript.path]
        )
        XCTAssertEqual(envWrapped?.interpreterName, "python3")
        XCTAssertEqual(envWrapped?.scriptPath, existingScript.path)
        XCTAssertEqual(envWrapped?.status, .scriptPresent)

        // Regular compiled binary should not be flagged as interpreter
        XCTAssertNil(NetGuardLogic.detectInterpreterScript(
            executablePath: "/usr/bin/true",
            programArguments: ["/usr/bin/true"]
        ))
    }

    func testPersistenceScanFlagsInterpreterEvenWhenBinaryIsAppleSigned() throws {
        let agentsDir = tempRoot.appendingPathComponent("Agents", isDirectory: true)
        try FileManager.default.createDirectory(at: agentsDir, withIntermediateDirectories: true)

        let scriptURL = tempRoot.appendingPathComponent("helper.sh")
        try "#!/bin/sh\necho hi\n".write(to: scriptURL, atomically: true, encoding: .utf8)

        let plistDict: [String: Any] = [
            "Label": "com.example.script.agent",
            "ProgramArguments": ["/bin/sh", scriptURL.path],
            "RunAtLoad": true
        ]
        let plistData = try PropertyListSerialization.data(fromPropertyList: plistDict, format: .xml, options: 0)
        try plistData.write(to: agentsDir.appendingPathComponent("com.example.script.plist"))

        let broker = NetGuardBroker(snapshotStoreURL: tempRoot.appendingPathComponent("snap.json"))
        let result = broker.scanPersistenceDetailed(directories: [("Test", agentsDir.path)])

        XCTAssertEqual(result.items.count, 1)
        let item = try XCTUnwrap(result.items.first)
        XCTAssertEqual(item.trustLevel, .appleSigned)
        XCTAssertEqual(item.interpreterInfo?.interpreterName, "sh")
        XCTAssertEqual(item.interpreterInfo?.scriptPath, scriptURL.path)
        XCTAssertEqual(item.interpreterInfo?.status, .scriptPresent)
        XCTAssertTrue(item.needsAttention, "Interpreter-backed Apple binary must still be surfaced for attention")
    }

    // MARK: - 3. lsof Failure vs No Connections vs Timeout

    func testLsofFailureNoConnectionsAndTimeoutAreDistinguished() {
        let noConnBroker = NetGuardBroker(
            snapshotStoreURL: nil,
            commandRunner: { _, _, _ in
                NetGuardCommandOutput(exitCode: 1, stdout: "", stderr: "")
            }
        )
        let noConnRes = noConnBroker.scanActiveConnectionsDetailed(forceRefresh: true)
        XCTAssertEqual(noConnRes.status, .noConnections)
        XCTAssertTrue(noConnRes.connections.isEmpty)

        let failedBroker = NetGuardBroker(
            snapshotStoreURL: nil,
            commandRunner: { _, _, _ in
                NetGuardCommandOutput(exitCode: 1, stdout: "", stderr: "lsof: permission denied")
            }
        )
        let failedRes = failedBroker.scanActiveConnectionsDetailed(forceRefresh: true)
        XCTAssertEqual(failedRes.status, .failed("lsof: permission denied"))
        XCTAssertTrue(failedRes.connections.isEmpty)

        let timedOutBroker = NetGuardBroker(
            snapshotStoreURL: nil,
            commandRunner: { _, _, _ in
                NetGuardCommandOutput(exitCode: -1, stdout: "", stderr: "", timedOut: true)
            }
        )
        let timeoutRes = timedOutBroker.scanActiveConnectionsDetailed(forceRefresh: true, timeout: 2.0)
        XCTAssertEqual(timeoutRes.status, .timedOut(2.0))
        XCTAssertTrue(timeoutRes.connections.isEmpty)
    }

    func testRealCommandRunnerEnforcesTimeout() {
        let start = Date()
        let out = NetGuardBroker.defaultCommandRunner(
            executable: "/bin/sleep",
            arguments: ["5"],
            timeout: 0.25
        )
        let elapsed = Date().timeIntervalSince(start)
        XCTAssertTrue(out.timedOut)
        XCTAssertLessThan(elapsed, 2.5, "Timed-out command must be terminated promptly")
    }

    // MARK: - 4. Address Scope Classification & lsof Unescaping

    func testAddressScopeClassificationAndLsofUnescaping() {
        XCTAssertEqual(NetGuardLogic.unescapeLsofString("Google\\x20Chrome"), "Google Chrome")
        XCTAssertEqual(NetGuardLogic.unescapeLsofString("\\xec\\x95\\x88\\xeb\\x85\\x95"), "안녕")

        XCTAssertEqual(NetGuardLogic.classifyEndpointScope("142.250.196.78:443"), .publicExternal)
        XCTAssertEqual(NetGuardLogic.classifyEndpointScope("[2606:4700:4700::1111]:443"), .publicExternal)
        XCTAssertEqual(NetGuardLogic.classifyEndpointScope("10.0.1.5:443"), .privateNetwork)
        XCTAssertEqual(NetGuardLogic.classifyEndpointScope("172.16.0.12:8080"), .privateNetwork)
        XCTAssertEqual(NetGuardLogic.classifyEndpointScope("172.31.255.1:80"), .privateNetwork)
        XCTAssertEqual(NetGuardLogic.classifyEndpointScope("172.32.0.1:80"), .publicExternal)
        XCTAssertEqual(NetGuardLogic.classifyEndpointScope("192.168.1.100:22"), .privateNetwork)
        XCTAssertEqual(NetGuardLogic.classifyEndpointScope("[::ffff:192.168.1.5]:443"), .privateNetwork)
        XCTAssertEqual(NetGuardLogic.classifyEndpointScope("169.254.12.34:80"), .linkLocal)
        XCTAssertEqual(NetGuardLogic.classifyEndpointScope("[fe80::1%en0]:443"), .linkLocal)
        XCTAssertEqual(NetGuardLogic.classifyEndpointScope("[fc00::1]:443"), .ipv6ULA)
        XCTAssertEqual(NetGuardLogic.classifyEndpointScope("[fd12:3456:789a::1]:8443"), .ipv6ULA)
        XCTAssertEqual(NetGuardLogic.classifyEndpointScope("127.0.0.1:5173"), .loopback)
        XCTAssertEqual(NetGuardLogic.classifyEndpointScope("[::1]:8080"), .loopback)
        XCTAssertEqual(NetGuardLogic.classifyEndpointScope("localhost:3000"), .loopback)

        let sample = """
        COMMAND           PID USER   FD   TYPE DEVICE SIZE/OFF NODE NAME
        Google\\x20Chrome 101 user   12u  IPv4 0x1111      0t0  TCP 192.168.0.10:50001->142.250.196.78:443 (ESTABLISHED)
        Google\\x20Chrome 102 user   13u  IPv4 0x1112      0t0  TCP 192.168.0.10:50002->192.168.0.1:80 (ESTABLISHED)
        mDNSResponder     200 user   14u  IPv6 0x1113      0t0  TCP [fe80::2]:5353->[fe80::1%en0]:5353 (ESTABLISHED)
        tailscaled        300 user   15u  IPv6 0x1114      0t0  TCP [fd7a::2]:41641->[fd7a:115c:a1e0::1]:443 (ESTABLISHED)
        """
        let rows = NetGuardBroker.parseLsofSocketOutput(sample)
        XCTAssertEqual(rows.count, 4)
        XCTAssertEqual(rows[0].processName, "Google Chrome")
        XCTAssertTrue(rows[0].isExternal)
        XCTAssertEqual(rows[0].remoteScope, .publicExternal)
        XCTAssertFalse(rows[1].isExternal)
        XCTAssertEqual(rows[1].remoteScope, .privateNetwork)
        XCTAssertFalse(rows[2].isExternal)
        XCTAssertEqual(rows[2].remoteScope, .linkLocal)
        XCTAssertFalse(rows[3].isExternal)
        XCTAssertEqual(rows[3].remoteScope, .ipv6ULA)

        let groups = NetGuardLogic.groupConnectionsByProcess(rows)
        XCTAssertEqual(groups.count, 3)
        XCTAssertEqual(groups[0].processName, "Google Chrome")
        XCTAssertEqual(groups[0].pids, [101, 102])
        XCTAssertEqual(groups[0].externalCount, 1)
        XCTAssertEqual(groups[0].privateCount, 1)

        let searchHits = NetGuardLogic.filterConnections(rows, query: "chrome", scopeFilter: .privateNetwork)
        XCTAssertEqual(searchHits.count, 1)
        XCTAssertEqual(searchHits[0].remoteEndpoint, "192.168.0.1:80")
    }

    // MARK: - 5. Unreadable Folders & Plists Reported

    func testUnreadableDirectoriesAndPlistsAreCounted() throws {
        let lockedDir = tempRoot.appendingPathComponent("LockedAgents", isDirectory: true)
        let normalDir = tempRoot.appendingPathComponent("NormalAgents", isDirectory: true)
        try FileManager.default.createDirectory(at: lockedDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: normalDir, withIntermediateDirectories: true)

        // Malformed plist
        let brokenPlist = normalDir.appendingPathComponent("broken.plist")
        try "not valid xml plist".write(to: brokenPlist, atomically: true, encoding: .utf8)

        // Valid plist
        let validDict: [String: Any] = [
            "Label": "com.example.ok",
            "ProgramArguments": ["/usr/bin/true"]
        ]
        let validData = try PropertyListSerialization.data(fromPropertyList: validDict, format: .xml, options: 0)
        try validData.write(to: normalDir.appendingPathComponent("ok.plist"))

        // Lock directory permissions (if running as non-root)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: lockedDir.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: lockedDir.path)
        }

        let broker = NetGuardBroker(snapshotStoreURL: tempRoot.appendingPathComponent("snap.json"))
        let result = broker.scanPersistenceDetailed(directories: [
            ("Locked", lockedDir.path),
            ("Normal", normalDir.path)
        ])

        XCTAssertEqual(result.items.count, 1)
        XCTAssertEqual(result.unreadablePlistCount, 1)
        if geteuid() != 0 {
            XCTAssertEqual(result.unreadableDirectoryCount, 1)
        }
    }

    // MARK: - 6. Persistence Diff (Added / Modified / Removed) & Legacy JSON Compatibility

    func testPersistenceDiffTracksAddedModifiedAndRemovedItems() throws {
        let dir = tempRoot.appendingPathComponent("DiffAgents", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let snapshotURL = tempRoot.appendingPathComponent("baseline.json")

        let plistA = dir.appendingPathComponent("a.plist")
        let plistB = dir.appendingPathComponent("b.plist")
        let plistC = dir.appendingPathComponent("c.plist")

        func writePlist(_ url: URL, label: String, prog: String, runAtLoad: Bool) throws {
            let dict: [String: Any] = ["Label": label, "ProgramArguments": [prog], "RunAtLoad": runAtLoad]
            let data = try PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0)
            try data.write(to: url)
        }

        try writePlist(plistA, label: "com.test.a", prog: "/usr/bin/true", runAtLoad: false)
        try writePlist(plistB, label: "com.test.b", prog: "/usr/bin/true", runAtLoad: false)

        let broker = NetGuardBroker(snapshotStoreURL: snapshotURL)
        let scan1 = broker.scanPersistenceDetailed(directories: [("Test", dir.path)])
        XCTAssertFalse(scan1.diff.hasBaseline)
        XCTAssertEqual(scan1.items.count, 2)

        // Modify A, remove B, add C
        try writePlist(plistA, label: "com.test.a", prog: "/nonexistent/changed", runAtLoad: true)
        try FileManager.default.removeItem(at: plistB)
        try writePlist(plistC, label: "com.test.c", prog: "/usr/bin/true", runAtLoad: true)

        let scan2 = broker.scanPersistenceDetailed(directories: [("Test", dir.path)])
        XCTAssertTrue(scan2.diff.hasBaseline)
        XCTAssertEqual(scan2.diff.added.map(\.label), ["com.test.c"])
        XCTAssertEqual(scan2.diff.modified.map(\.current.label), ["com.test.a"])
        XCTAssertEqual(scan2.diff.removed.map(\.label), ["com.test.b"])
        XCTAssertEqual(scan2.diff.changeKind(forPlistPath: plistC.path), .added)
        XCTAssertEqual(scan2.diff.changeKind(forPlistPath: plistA.path), .modified)
        XCTAssertEqual(scan2.diff.changeKind(forPlistPath: plistB.path), .removed)

        let onlyChanged = NetGuardLogic.filterPersistenceItems(
            scan2.items,
            query: "",
            onlyAttention: false,
            onlyChanged: true,
            diff: scan2.diff
        )
        XCTAssertEqual(onlyChanged.count, 2)

        // A later scan (background, relaunch) must keep showing changes the user has not reviewed yet.
        let relaunched = NetGuardBroker(snapshotStoreURL: snapshotURL)
        let scan3 = relaunched.scanPersistenceDetailed(directories: [("Test", dir.path)])
        XCTAssertEqual(scan3.diff, scan2.diff)

        let acknowledged = try XCTUnwrap(relaunched.acknowledgePersistenceChanges(in: scan3))
        XCTAssertTrue(acknowledged.diff.hasBaseline && acknowledged.diff.isEmpty)
        let scan4 = relaunched.scanPersistenceDetailed(directories: [("Test", dir.path)])
        XCTAssertTrue(scan4.diff.hasBaseline && scan4.diff.isEmpty)

        // An item that became unreadable is not a removed one, also after another review.
        try "broken".write(to: plistC, atomically: true, encoding: .utf8)
        let scan5 = relaunched.scanPersistenceDetailed(directories: [("Test", dir.path)])
        XCTAssertEqual(scan5.unreadablePlistCount, 1)
        XCTAssertTrue(scan5.diff.removed.isEmpty)
        XCTAssertNotNil(relaunched.acknowledgePersistenceChanges(in: scan5))
        try writePlist(plistC, label: "com.test.c", prog: "/usr/bin/true", runAtLoad: true)
        XCTAssertTrue(relaunched.scanPersistenceDetailed(directories: [("Test", dir.path)]).diff.isEmpty)
    }

    func testPartialScanDoesNotReportUnreachedItemsAsRemoved() {
        let old = PersistenceItem(label: "a", plistPath: "/x/a.plist", executablePath: "/usr/bin/true", scope: "T", runAtLoad: false, trustLevel: .appleSigned)
        let previous = PersistenceSnapshot(capturedAt: Date(), items: [PersistenceSnapshotItem(from: old)])
        XCTAssertTrue(NetGuardLogic.computePersistenceDiff(previous: previous, current: [], isPartial: true).removed.isEmpty)
        XCTAssertEqual(NetGuardLogic.computePersistenceDiff(previous: previous, current: []).removed.count, 1)
    }

    func testLegacyPersistenceSnapshotJSONDecodesSafely() throws {
        // Minimal legacy JSON missing version, capturedAt, scriptPath, scriptStatus, plistSHA256
        let legacyJSON = """
        {
          "items": [
            {
              "label": "com.legacy.agent",
              "plistPath": "/Library/LaunchAgents/com.legacy.agent.plist",
              "executablePath": "/usr/local/bin/legacy",
              "scope": "System",
              "runAtLoad": true,
              "trustLevel": "unsignedWarning"
            }
          ]
        }
        """
        let decoded = try JSONDecoder().decode(PersistenceSnapshot.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(decoded.version, 1)
        XCTAssertEqual(decoded.items.count, 1)
        XCTAssertEqual(decoded.items[0].label, "com.legacy.agent")
        XCTAssertEqual(decoded.items[0].trustLevel, .unsignedWarning)
        XCTAssertNil(decoded.items[0].scriptPath)
        XCTAssertNil(decoded.items[0].plistSHA256)
    }

    // MARK: - 7. Headless Lifecycle (Activate / Suspend / Teardown without UI)

    func testBrokerRunsHeadlessOnActivateWithoutOpeningView() {
        let exp = expectation(description: "Background scan runs after activate")
        let sampleLsof = """
        COMMAND PID USER FD TYPE DEVICE SIZE/OFF NODE NAME
        Safari  42  user 8u IPv4 0x1    0t0      TCP  10.0.0.2:55000->1.1.1.1:443 (ESTABLISHED)
        """
        let broker = NetGuardBroker(
            snapshotStoreURL: tempRoot.appendingPathComponent("headless.json"),
            commandRunner: { _, _, _ in
                NetGuardCommandOutput(exitCode: 0, stdout: sampleLsof)
            },
            wifiProvider: {
                WiFiDiagnosticsSnapshot(
                    ssid: "Lab-5G",
                    channel: 44,
                    bandLabel: "5 GHz",
                    rssiDBm: -50,
                    noiseDBm: -92,
                    transmitRateMbps: 866,
                    securityLabel: "WPA3"
                )
            },
            backgroundPersistenceDirectories: []
        )

        broker.activate(refreshInterval: 60.0, authorizedConnections: {
            broker.scanActiveConnectionsDetailed(forceRefresh: true)
        })
        XCTAssertTrue(broker.isMonitoringActive)

        DispatchQueue.global().async {
            for _ in 0..<40 {
                if broker.completedBackgroundScanCount > 0 {
                    exp.fulfill()
                    return
                }
                Thread.sleep(forTimeInterval: 0.05)
            }
        }

        wait(for: [exp], timeout: 3.0)
        let snap = broker.cachedSnapshot()
        XCTAssertEqual(snap.connectionsResult.status, .succeeded)
        XCTAssertEqual(snap.connectionsResult.connections.count, 1)
        XCTAssertEqual(snap.wifi?.ssid, "Lab-5G")

        broker.suspend()
        XCTAssertFalse(broker.isMonitoringActive)
        broker.teardown()
        XCTAssertTrue(broker.cachedSnapshot().connectionsResult.connections.isEmpty)
    }

    func testSuspensionInvalidatesStaleBackgroundWorkAcrossRestart() {
        let entered = expectation(description: "old generation began")
        let restarted = expectation(description: "new generation read Wi-Fi")
        let release = DispatchSemaphore(value: 0)
        let broker = NetGuardBroker(snapshotStoreURL: nil,
            commandRunner: { _, _, _ in XCTFail("Unexpected local command"); return NetGuardCommandOutput(exitCode: 1, stdout: "") },
            wifiProvider: { restarted.fulfill(); return nil }, backgroundPersistenceDirectories: [])
        let result = ConnectionScanResult(connections: [], status: .noConnections, scannedAt: Date())
        broker.activate(refreshInterval: 60, authorizedConnections: {
            entered.fulfill()
            _ = release.wait(timeout: .now() + 5)
            return result
        })
        wait(for: [entered], timeout: 3)
        broker.suspend()
        XCTAssertFalse(broker.isMonitoringActive)
        broker.activate(refreshInterval: 60, authorizedConnections: { result })
        release.signal()
        wait(for: [restarted], timeout: 3)
        broker.suspend()
        XCTAssertFalse(broker.isMonitoringActive)
    }

    func testBackgroundMonitoringRequiresAuthorizedProvider() {
        let broker = NetGuardBroker(snapshotStoreURL: nil,
            commandRunner: { _, _, _ in XCTFail("Unexpected local command"); return NetGuardCommandOutput(exitCode: 1, stdout: "") },
            wifiProvider: { XCTFail("Unexpected Wi-Fi read"); return nil }, backgroundPersistenceDirectories: [])
        broker.activate(refreshInterval: 60)
        XCTAssertFalse(broker.isMonitoringActive)
        XCTAssertEqual(broker.completedBackgroundScanCount, 0)
    }

    // MARK: - 8. 10-Language Localization Parity

    func testNetGuardLocalizationCoversAll10LanguagesWithExactKeyParity() {
        let baseKeys = Set(L10nNetGuardTables.enTable.keys)
        XCTAssertGreaterThanOrEqual(baseKeys.count, 50)
        for key in baseKeys {
            XCTAssertTrue(key.hasPrefix("netguard."), "Key must be namespaced with netguard.: \(key)")
        }

        for lang in ResolvedLanguage.allCases {
            let table = L10nNetGuardTables.table(for: lang)
            let missing = baseKeys.subtracting(table.keys)
            let extra = Set(table.keys).subtracting(baseKeys)
            XCTAssertTrue(missing.isEmpty, "Missing keys in \(lang.rawValue): \(missing.sorted())")
            XCTAssertTrue(extra.isEmpty, "Extra keys in \(lang.rawValue): \(extra.sorted())")
            for key in baseKeys {
                let value = L10n.t(key, lang: lang)
                XCTAssertFalse(value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "Empty value for \(lang.rawValue).\(key)")
            }
        }
    }
}
