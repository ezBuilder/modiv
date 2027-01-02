import AppKit
import Darwin
import Foundation
import ModivBrokers
import ModivCore
import XCTest

final class DaemonLifecycleAndUpdaterTests: XCTestCase {

    // MARK: - Helper Utilities

    private func makeSignedDummyApp(
        at appURL: URL,
        bundleID: String = "app.ezbuilder.modiv",
        version: String
    ) throws {
        let fm = FileManager.default
        let macOSDir = appURL.appendingPathComponent("Contents/MacOS", isDirectory: true)
        try fm.createDirectory(at: macOSDir, withIntermediateDirectories: true)

        let execURL = macOSDir.appendingPathComponent("Modiv")
        let script = "#!/bin/sh\nexit 0\n"
        try script.write(to: execURL, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: NSNumber(value: Int16(0o755))], ofItemAtPath: execURL.path)

        let plist: [String: Any] = [
            "CFBundleIdentifier": bundleID,
            "CFBundleName": "Modiv",
            "CFBundleExecutable": "Modiv",
            "CFBundlePackageType": "APPL",
            "CFBundleShortVersionString": version,
            "CFBundleVersion": "1"
        ]
        let plistData = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try plistData.write(to: appURL.appendingPathComponent("Contents/Info.plist"))

        let sign = Process()
        sign.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        sign.arguments = ["--force", "--deep", "--sign", "-", appURL.path]
        try sign.run()
        sign.waitUntilExit()
        XCTAssertEqual(sign.terminationStatus, 0, "Ad-hoc codesign failed for \(appURL.path)")
    }

    private func makeZip(of appURL: URL, to zipURL: URL) throws {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        proc.arguments = ["-c", "-k", "--keepParent", appURL.path, zipURL.path]
        try proc.run()
        proc.waitUntilExit()
        XCTAssertEqual(proc.terminationStatus, 0, "ditto zip failed")
    }

    private func waitForFile(_ url: URL, timeout: TimeInterval = 10.0) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if FileManager.default.fileExists(atPath: url.path) {
                return true
            }
            Thread.sleep(forTimeInterval: 0.05)
        }
        return false
    }

    // MARK: - 1. Daemon Lifecycle & Orphan Scoping Tests

    func testParseParentPIDVariants() {
        XCTAssertEqual(ModivDaemonLifecycle.parseParentPID(from: ["Modiv", "--core-daemon", "--parent-pid", "4242"]), 4242)
        XCTAssertEqual(ModivDaemonLifecycle.parseParentPID(from: ["Modiv", "--core-daemon", "--parent-pid=9876"]), 9876)
        XCTAssertNil(ModivDaemonLifecycle.parseParentPID(from: ["Modiv", "--core-daemon"]))
        XCTAssertNil(ModivDaemonLifecycle.parseParentPID(from: ["Modiv", "--parent-pid", "1"]))
        XCTAssertNil(ModivDaemonLifecycle.parseParentPID(from: ["Modiv", "--parent-pid", "not-a-pid"]))
    }

    func testCanonicalBundlePathResolvesAppAndBinary() {
        XCTAssertEqual(
            ModivDaemonLifecycle.canonicalBundlePath(forExecutablePath: "/tmp/FakeModiv.app/Contents/MacOS/Modiv"),
            URL(fileURLWithPath: "/tmp/FakeModiv.app").resolvingSymlinksInPath().standardizedFileURL.path
        )
        XCTAssertEqual(
            ModivDaemonLifecycle.canonicalBundlePath(forExecutablePath: "/usr/bin/true"),
            URL(fileURLWithPath: "/usr/bin/true").resolvingSymlinksInPath().standardizedFileURL.path
        )
    }

    func testOrphanDiscoveryAndSinglePIDTerminationScopedStrictlyToOwnBundle() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("ModivLifecycleTest-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }

        let bundleA = root.appendingPathComponent("BundleA/Modiv.app", isDirectory: true)
        let bundleB = root.appendingPathComponent("BundleB/Modiv.app", isDirectory: true)
        let execA = bundleA.appendingPathComponent("Contents/MacOS/Modiv")
        let execB = bundleB.appendingPathComponent("Contents/MacOS/Modiv")
        try fm.createDirectory(at: execA.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.createDirectory(at: execB.deletingLastPathComponent(), withIntermediateDirectories: true)

        // Copy /bin/bash (not /bin/sh, which execs /bin/bash on macOS) and ad-hoc sign it for Apple Silicon AMFI
        try fm.copyItem(atPath: "/bin/bash", toPath: execA.path)
        try fm.copyItem(atPath: "/bin/bash", toPath: execB.path)
        for target in [execA.path, execB.path] {
            let sign = Process()
            sign.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
            sign.arguments = ["--force", "--sign", "-", target]
            sign.standardOutput = Pipe()
            sign.standardError = Pipe()
            try sign.run()
            sign.waitUntilExit()
            XCTAssertEqual(sign.terminationStatus, 0, "ad-hoc codesign failed for \(target)")
        }

        let procA = Process()
        procA.executableURL = execA
        procA.arguments = ["-c", "trap 'exit 0' TERM; sleep 30 & wait", "Modiv", "--core-daemon"]
        try procA.run()

        let procB = Process()
        procB.executableURL = execB
        procB.arguments = ["-c", "trap 'exit 0' TERM; sleep 30 & wait", "Modiv", "--core-daemon"]
        try procB.run()

        defer {
            if procA.isRunning { procA.terminate() }
            if procB.isRunning { procB.terminate() }
        }

        // Wait briefly for proc_pidpath / KERN_PROCARGS2 to stabilize
        Thread.sleep(forTimeInterval: 0.15)

        let pidA = procA.processIdentifier
        let pidB = procB.processIdentifier
        XCTAssertTrue(ModivDaemonLifecycle.isPID(pidA, ownedByBundlePath: bundleA.path))
        XCTAssertFalse(ModivDaemonLifecycle.isPID(pidB, ownedByBundlePath: bundleA.path))

        let orphansInA = ModivDaemonLifecycle.findOrphanDaemonPIDs(bundlePath: bundleA.path)
        XCTAssertEqual(orphansInA, [pidA], "Must find ONLY BundleA's daemon PID and never BundleB's")

        let terminated = ModivDaemonLifecycle.terminatePIDsGracefully(
            [pidA, pidB],
            bundlePath: bundleA.path,
            timeoutSeconds: 1.5
        )
        XCTAssertEqual(terminated, [pidA], "Must signal ONLY PIDs verified inside BundleA")
        procA.waitUntilExit()
        XCTAssertFalse(ModivDaemonLifecycle.isProcessAlive(pidA))
        XCTAssertTrue(ModivDaemonLifecycle.isProcessAlive(pidB), "BundleB process must remain untouched")
    }

    func testParentExitWatcherFiresWhenParentProcessExits() throws {
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/bin/sleep")
        child.arguments = ["0.3"]
        try child.run()

        let expectation = expectation(description: "ParentExitWatcher fires on parent exit")
        let watcher = ModivParentExitWatcher(parentPID: child.processIdentifier, pollIntervalSeconds: 0.15) {
            expectation.fulfill()
        }
        defer { watcher.cancel() }

        wait(for: [expectation], timeout: 3.0)
        child.waitUntilExit()
    }

    // MARK: - 2. External Install Helper: Swap, Wait-PID, Quarantine & Rollback Tests

    func testInstallHelperWaitsForPIDAndSwapsBundleAtomically() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("ModivHelperSwapTest-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }
        try fm.createDirectory(at: root, withIntermediateDirectories: true)

        let targetApp = root.appendingPathComponent("Modiv.app", isDirectory: true)
        let incomingApp = root.appendingPathComponent("Incoming/Modiv.app", isDirectory: true)
        let zipURL = root.appendingPathComponent("Modiv-1.1.0.zip")

        try makeSignedDummyApp(at: targetApp, version: "1.0.0")
        try makeSignedDummyApp(at: incomingApp, version: "1.1.0")
        try makeZip(of: incomingApp, to: zipURL)

        let staged = try ModivAppSelfUpdater.stageAndVerifyArchive(
            zipURL,
            for: targetApp,
            expectedBundleID: "app.ezbuilder.modiv",
            expectedTeamID: nil,
            sha256Verified: true
        )
        defer { try? fm.removeItem(at: staged.workDir) }

        // Spawn a short-lived process to verify the helper waits for it before swapping
        let dummyAppProc = Process()
        dummyAppProc.executableURL = URL(fileURLWithPath: "/bin/sleep")
        dummyAppProc.arguments = ["0.4"]
        try dummyAppProc.run()

        let plan = try ModivAppSelfUpdater.prepareInstallHelper(
            staged: staged,
            waitPIDs: [dummyAppProc.processIdentifier],
            relaunch: false,
            waitTimeoutSeconds: 5
        )
        XCTAssertFalse(plan.helperScriptURL.path.hasPrefix(targetApp.path), "Helper script must live outside target .app bundle")

        _ = try ModivAppSelfUpdater.launchInstallHelper(plan)
        XCTAssertTrue(waitForFile(plan.statusFileURL, timeout: 10.0), "Helper did not write status file in time")
        dummyAppProc.waitUntilExit()

        let statusText = try String(contentsOf: plan.statusFileURL, encoding: .utf8)
        XCTAssertTrue(statusText.contains("status=ok"), "Unexpected helper status: \(statusText)")
        XCTAssertTrue(statusText.contains("version=1.1.0"), "Expected version=1.1.0 in status: \(statusText)")
        XCTAssertFalse(fm.fileExists(atPath: plan.backupAppURL.path), "Backup must be deleted after successful swap")

        let installedSig = try ModivAppSelfUpdater.inspectSignedBundle(at: targetApp)
        XCTAssertEqual(installedSig.version, "1.1.0")
        XCTAssertEqual(installedSig.bundleID, "app.ezbuilder.modiv")
    }

    func testInstallHelperRollsBackOnFailureInjectionAfterBackupAndPostVerify() throws {
        for failureStage in ["after_backup", "post_verify"] {
            let fm = FileManager.default
            let root = fm.temporaryDirectory.appendingPathComponent("ModivHelperRollback-\(failureStage)-\(UUID().uuidString)", isDirectory: true)
            defer { try? fm.removeItem(at: root) }
            try fm.createDirectory(at: root, withIntermediateDirectories: true)

            let targetApp = root.appendingPathComponent("Modiv.app", isDirectory: true)
            let incomingApp = root.appendingPathComponent("Incoming/Modiv.app", isDirectory: true)
            let zipURL = root.appendingPathComponent("Modiv-1.1.0.zip")

            try makeSignedDummyApp(at: targetApp, version: "1.0.0")
            try makeSignedDummyApp(at: incomingApp, version: "1.1.0")
            try makeZip(of: incomingApp, to: zipURL)

            let staged = try ModivAppSelfUpdater.stageAndVerifyArchive(
                zipURL,
                for: targetApp,
                expectedBundleID: "app.ezbuilder.modiv",
                expectedTeamID: nil,
                sha256Verified: true
            )
            defer { try? fm.removeItem(at: staged.workDir) }

            let plan = try ModivAppSelfUpdater.prepareInstallHelper(
                staged: staged,
                waitPIDs: [],
                relaunch: false,
                waitTimeoutSeconds: 5,
                injectFailureStage: failureStage
            )
            _ = try ModivAppSelfUpdater.launchInstallHelper(plan)
            XCTAssertTrue(waitForFile(plan.statusFileURL, timeout: 10.0), "Rollback helper did not finish for \(failureStage)")

            let statusText = try String(contentsOf: plan.statusFileURL, encoding: .utf8)
            XCTAssertTrue(statusText.contains("status=rolled_back"), "Expected rollback status for \(failureStage), got: \(statusText)")
            XCTAssertFalse(fm.fileExists(atPath: plan.backupAppURL.path), "Backup must be moved back into targetAppURL")

            let restoredSig = try ModivAppSelfUpdater.inspectSignedBundle(at: targetApp)
            XCTAssertEqual(restoredSig.version, "1.0.0", "Original v1.0.0 bundle must be restored intact after \(failureStage)")
        }
    }

    // MARK: - 3. Status Bar Monochrome Update Dot Test

    func testMenuBarTemplateImageWithUpdateDotHasFourSeparatedComponents() {
        let image = ModivMarkRenderer.menuBarTemplateImage(size: 18, hasUpdateDot: true)
        XCTAssertTrue(image.isTemplate)
        XCTAssertGreaterThan(image.size.width, 18)
        XCTAssertEqual(image.size.height, 18)

        for scale in [1, 2] {
            let pw = Int(ceil(image.size.width)) * scale
            let ph = Int(ceil(image.size.height)) * scale
            guard let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: pw,
                pixelsHigh: ph,
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bytesPerRow: pw * 4,
                bitsPerPixel: 32
            ) else {
                XCTFail("Failed to allocate bitmap rep")
                return
            }
            rep.size = image.size
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            image.draw(in: NSRect(origin: .zero, size: image.size))
            NSGraphicsContext.restoreGraphicsState()

            var visited = Array(repeating: false, count: pw * ph)
            var components = 0
            for y in 0..<ph {
                for x in 0..<pw {
                    let idx = y * pw + x
                    guard !visited[idx] else { continue }
                    let alpha = rep.colorAt(x: x, y: y)?.alphaComponent ?? 0
                    guard alpha > 0.35 else { continue }
                    components += 1
                    var stack = [(x, y)]
                    visited[idx] = true
                    while let (cx, cy) = stack.popLast() {
                        for (dx, dy) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
                            let nx = cx + dx
                            let ny = cy + dy
                            guard nx >= 0, nx < pw, ny >= 0, ny < ph else { continue }
                            let nIdx = ny * pw + nx
                            guard !visited[nIdx] else { continue }
                            if (rep.colorAt(x: nx, y: ny)?.alphaComponent ?? 0) > 0.35 {
                                visited[nIdx] = true
                                stack.append((nx, ny))
                            }
                        }
                    }
                }
            }
            XCTAssertEqual(components, 4, "Expected 3 mark pieces + 1 monochrome dot at \(scale)x")
        }
    }
}
