import Foundation
import Darwin
import XCTest
@testable import ModivCore

final class ClipboardProcessHandoffTests: XCTestCase {
    private final class Fixture {
        let process: Process
        let input: FileHandle
        let output: FileHandle
        let errors: FileHandle

        init(executable: URL, root: URL) throws {
            process = Process()
            process.executableURL = executable
            process.arguments = [root.path]
            let toChild = Pipe(), fromChild = Pipe(), errorPipe = Pipe()
            process.standardInput = toChild
            process.standardOutput = fromChild
            process.standardError = errorPipe
            input = toChild.fileHandleForWriting
            output = fromChild.fileHandleForReading
            errors = errorPipe.fileHandleForReading
            try process.run()
            // The parent must not keep the child's pipe ends open after launch.
            try? toChild.fileHandleForReading.close()
            try? fromChild.fileHandleForWriting.close()
            try? errorPipe.fileHandleForWriting.close()
        }

        func send(_ command: String) throws -> [String: Any] {
            do { try input.write(contentsOf: Data((command + "\n").utf8)) }
            catch { throw failure("input closed") }
            var line = Data()
            while true {
                var descriptor = pollfd(fd: output.fileDescriptor, events: Int16(POLLIN), revents: 0)
                guard poll(&descriptor, 1, 5_000) > 0 else { throw failure("response timed out") }
                guard let byte = try output.read(upToCount: 1), !byte.isEmpty else {
                    throw failure("output closed")
                }
                if byte[byte.startIndex] == 10 { break }
                line.append(byte)
                guard line.count <= 4096 else { throw failure("response exceeded limit") }
            }
            guard let result = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else {
                throw failure("invalid response")
            }
            return result
        }

        private func failure(_ reason: String) -> NSError {
            stop()
            let text = String(decoding: errors.readDataToEndOfFile(), as: UTF8.self)
            let marker = text.split(separator: "\n").first { $0.hasPrefix("fixture_error_kind=") }
            let detail = marker.map(String.init) ?? "fixture_terminated"
            return NSError(domain: "ModivLifecycleFixture", code: Int(process.terminationStatus),
                           userInfo: [NSLocalizedDescriptionKey: "\(reason), \(detail)"])
        }

        func stop() {
            if process.isRunning { process.terminate() }
            process.waitUntilExit()
        }
        deinit { stop() }
    }

    @MainActor
    func testTwoProcessesPauseHandoffAndRestart() throws {
        let packageRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let fixtureURL = packageRoot.appendingPathComponent(".build/debug/ModivLifecycleFixture")
        guard FileManager.default.isExecutableFile(atPath: fixtureURL.path) else {
            throw XCTSkip("Build the ModivLifecycleFixture product to run the two-process test.")
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let seed = try PluginHost(vaultRootURL: root, keychain: InMemoryKeychainVault())
        _ = try seed.installFlagship(manifest: FlagshipCatalog.clipboardManifest, recordDownload: false)
        seed.toggleRestrictedMode(pluginID: FlagshipCatalog.clipboardID)
        let gui = try Fixture(executable: fixtureURL, root: root)
        let guiPaused = try gui.send("sync")
        var daemon = try Fixture(executable: fixtureURL, root: root)
        defer { gui.stop(); daemon.stop() }

        let daemonPaused = try daemon.send("sync")
        for paused in [guiPaused, daemonPaused] {
            XCTAssertEqual(paused["state"] as? String, "restricted")
            XCTAssertEqual(paused["reads"] as? Int, 0)
            XCTAssertEqual(paused["timers"] as? Int, 0)
        }
        try seed.vault.setKV(pluginID: FlagshipCatalog.clipboardID, key: "history_consent", value: "true")
        XCTAssertEqual(try gui.send("resume")["monitor"] as? Bool, true)
        XCTAssertEqual(try daemon.send("sync")["monitor"] as? Bool, false)

        for _ in 0..<20 {
            XCTAssertEqual(try gui.send("release")["monitor"] as? Bool, false)
            XCTAssertEqual(try daemon.send("sync")["monitor"] as? Bool, true)
            let daemonRead = try daemon.send("tick")
            XCTAssertEqual(daemonRead["monitor"] as? Bool, true)
            let paused = try daemon.send("pause")
            let readsAtPause = paused["reads"] as? Int
            XCTAssertEqual(paused["monitor"] as? Bool, false)
            XCTAssertEqual(try daemon.send("tick")["reads"] as? Int, readsAtPause)
            XCTAssertEqual(try gui.send("sync")["state"] as? String, "restricted")
            XCTAssertEqual(try gui.send("resume")["monitor"] as? Bool, true)
            XCTAssertEqual(try daemon.send("sync")["monitor"] as? Bool, false)
            XCTAssertEqual(try gui.send("tick")["monitor"] as? Bool, true)
        }
        _ = try gui.send("release")
        XCTAssertEqual(try daemon.send("sync")["monitor"] as? Bool, true)
        daemon.stop()
        XCTAssertEqual(try gui.send("sync")["monitor"] as? Bool, true)
        daemon = try Fixture(executable: fixtureURL, root: root)
        XCTAssertEqual(try daemon.send("sync")["monitor"] as? Bool, false)
        _ = try gui.send("release")
        XCTAssertEqual(try daemon.send("sync")["monitor"] as? Bool, true)
    }
}
