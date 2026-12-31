import Darwin
import Foundation
import XCTest
@testable import ModivBrokers
@testable import ModivCore

final class DevOpsRound17Tests: XCTestCase {

    // MARK: - 1. Safe Process Termination Guard Tests (No Real Processes Killed)

    func testTerminationGuardBlocksSystemPIDAndSelfPID() async {
        var sentSignals: [(Int32, Int32)] = []
        let inspect: (Int32) -> ProcessIdentitySnapshot? = { pid in
            ProcessIdentitySnapshot(
                pid: pid,
                uid: 501,
                startTimeSec: 1_700_000_000,
                startTimeUsec: 123,
                executablePath: "/Users/dev/bin/test",
                processName: "test",
                parentPID: 1
            )
        }

        let pid1 = await ProcessTerminationGuard.executeSafeTermination(
            pid: 1,
            expectedIdentity: nil,
            escalateToSIGKILL: true,
            graceMs: 10,
            currentPID: 4200,
            currentUID: 501,
            inspect: inspect,
            sendSignal: { pid, sig in sentSignals.append((pid, sig)); return 0 },
            sleep: { _ in }
        )
        XCTAssertFalse(pid1.ok)
        XCTAssertEqual(pid1.errorCode, .systemPIDBlocked)

        let selfRes = await ProcessTerminationGuard.executeSafeTermination(
            pid: 4200,
            expectedIdentity: nil,
            escalateToSIGKILL: true,
            graceMs: 10,
            currentPID: 4200,
            currentUID: 501,
            inspect: inspect,
            sendSignal: { pid, sig in sentSignals.append((pid, sig)); return 0 },
            sleep: { _ in }
        )
        XCTAssertFalse(selfRes.ok)
        XCTAssertEqual(selfRes.errorCode, .selfPIDBlocked)

        XCTAssertTrue(sentSignals.isEmpty, "차단된 PID에는 어떤 시그널도 전송하면 안 됩니다.")
    }

    func testTerminationGuardBlocksSystemProcessesAndOtherUIDs() async {
        var sentSignals: [(Int32, Int32)] = []
        let snapshots: [Int32: ProcessIdentitySnapshot] = [
            200: ProcessIdentitySnapshot(
                pid: 200, uid: 0, startTimeSec: 100, startTimeUsec: 0,
                executablePath: "/usr/local/bin/helper", processName: "launchd_helper", parentPID: 1
            ),
            201: ProcessIdentitySnapshot(
                pid: 201, uid: 501, startTimeSec: 100, startTimeUsec: 0,
                executablePath: "/System/Library/CoreServices/Finder.app/Contents/MacOS/Finder", processName: "finder_helper", parentPID: 1
            ),
            202: ProcessIdentitySnapshot(
                pid: 202, uid: 501, startTimeSec: 100, startTimeUsec: 0,
                executablePath: "/opt/custom/WindowServer", processName: "WindowServer", parentPID: 1
            ),
            203: ProcessIdentitySnapshot(
                pid: 203, uid: 502, startTimeSec: 100, startTimeUsec: 0,
                executablePath: "/opt/homebrew/bin/node", processName: "node", parentPID: 1
            ),
        ]

        let run: (Int32) async -> ProcessTerminationReport = { pid in
            await ProcessTerminationGuard.executeSafeTermination(
                pid: pid,
                expectedIdentity: nil,
                escalateToSIGKILL: true,
                graceMs: 10,
                currentPID: 4200,
                currentUID: 501,
                inspect: { snapshots[$0] },
                sendSignal: { p, sig in sentSignals.append((p, sig)); return 0 },
                sleep: { _ in }
            )
        }

        let r0 = await run(200)
        XCTAssertEqual(r0.errorCode, .systemProcessBlocked)

        let r1 = await run(201)
        XCTAssertEqual(r1.errorCode, .systemProcessBlocked)

        let r2 = await run(202)
        XCTAssertEqual(r2.errorCode, .systemProcessBlocked)

        let r3 = await run(203)
        XCTAssertEqual(r3.errorCode, .notOwnedByCurrentUser)

        XCTAssertTrue(sentSignals.isEmpty)
    }

    func testTerminationGuardBlocksPIDReuseBeforeSIGTERM() async {
        var sentSignals: [(Int32, Int32)] = []
        let expected = ProcessIdentitySnapshot(
            pid: 9001, uid: 501, startTimeSec: 1_700_000_000, startTimeUsec: 555,
            executablePath: "/opt/homebrew/bin/node", processName: "node", parentPID: 100
        )
        let reusedByDifferentStart = ProcessIdentitySnapshot(
            pid: 9001, uid: 501, startTimeSec: 1_700_000_099, startTimeUsec: 111,
            executablePath: "/opt/homebrew/bin/node", processName: "node", parentPID: 100
        )
        let reusedByDifferentPath = ProcessIdentitySnapshot(
            pid: 9001, uid: 501, startTimeSec: 1_700_000_000, startTimeUsec: 555,
            executablePath: "/opt/homebrew/bin/python3", processName: "python3", parentPID: 100
        )

        let res1 = await ProcessTerminationGuard.executeSafeTermination(
            pid: 9001,
            expectedIdentity: expected,
            escalateToSIGKILL: true,
            graceMs: 10,
            currentPID: 4200,
            currentUID: 501,
            inspect: { _ in reusedByDifferentStart },
            sendSignal: { pid, sig in sentSignals.append((pid, sig)); return 0 },
            sleep: { _ in }
        )
        XCTAssertFalse(res1.ok)
        XCTAssertEqual(res1.errorCode, .pidReusedIdentityMismatch)

        let res2 = await ProcessTerminationGuard.executeSafeTermination(
            pid: 9001,
            expectedIdentity: expected,
            escalateToSIGKILL: true,
            graceMs: 10,
            currentPID: 4200,
            currentUID: 501,
            inspect: { _ in reusedByDifferentPath },
            sendSignal: { pid, sig in sentSignals.append((pid, sig)); return 0 },
            sleep: { _ in }
        )
        XCTAssertFalse(res2.ok)
        XCTAssertEqual(res2.errorCode, .pidReusedIdentityMismatch)
        XCTAssertTrue(sentSignals.isEmpty)
    }

    func testTerminationGuardStopsEscalationIfPIDReusedDuringGraceWindow() async {
        var sentSignals: [(Int32, Int32)] = []
        var inspectCalls = 0
        let original = ProcessIdentitySnapshot(
            pid: 9002, uid: 501, startTimeSec: 1_700_000_100, startTimeUsec: 200,
            executablePath: "/opt/homebrew/bin/node", processName: "vite", parentPID: 100
        )
        let reusedAfterTerm = ProcessIdentitySnapshot(
            pid: 9002, uid: 501, startTimeSec: 1_700_000_101, startTimeUsec: 900,
            executablePath: "/opt/homebrew/bin/postgres", processName: "postgres", parentPID: 100
        )

        let res = await ProcessTerminationGuard.executeSafeTermination(
            pid: 9002,
            expectedIdentity: original,
            escalateToSIGKILL: true,
            graceMs: 50,
            currentPID: 4200,
            currentUID: 501,
            inspect: { _ in
                inspectCalls += 1
                return inspectCalls == 1 ? original : reusedAfterTerm
            },
            sendSignal: { pid, sig in
                sentSignals.append((pid, sig))
                return 0
            },
            sleep: { _ in }
        )

        XCTAssertTrue(res.ok)
        XCTAssertEqual(res.signal, "SIGTERM")
        XCTAssertFalse(res.escalated)
        XCTAssertEqual(sentSignals.count, 1)
        XCTAssertEqual(sentSignals.first?.1, SIGTERM, "PID가 재사용되었으면 SIGKILL로 승격하면 안 됩니다.")
    }

    func testTerminationGuardEscalatesAndReportsEPERMHonestly() async {
        let original = ProcessIdentitySnapshot(
            pid: 9003, uid: 501, startTimeSec: 1_700_000_200, startTimeUsec: 10,
            executablePath: "/opt/homebrew/bin/node", processName: "node", parentPID: 100
        )

        // Case A: Escalates to SIGKILL when still alive with same identity
        var sentSignals: [Int32] = []
        let escalated = await ProcessTerminationGuard.executeSafeTermination(
            pid: 9003,
            expectedIdentity: original,
            escalateToSIGKILL: true,
            graceMs: 10,
            currentPID: 4200,
            currentUID: 501,
            inspect: { _ in original },
            sendSignal: { _, sig in
                sentSignals.append(sig)
                return 0
            },
            sleep: { _ in }
        )
        XCTAssertTrue(escalated.ok)
        XCTAssertEqual(escalated.signal, "SIGKILL")
        XCTAssertTrue(escalated.escalated)
        XCTAssertEqual(sentSignals, [SIGTERM, SIGKILL])

        // Case B: EPERM reported honestly
        let denied = await ProcessTerminationGuard.executeSafeTermination(
            pid: 9003,
            expectedIdentity: original,
            escalateToSIGKILL: true,
            graceMs: 10,
            currentPID: 4200,
            currentUID: 501,
            inspect: { _ in original },
            sendSignal: { _, _ in EPERM },
            sleep: { _ in }
        )
        XCTAssertFalse(denied.ok)
        XCTAssertEqual(denied.errorCode, .permissionDenied)
        XCTAssertEqual(denied.errnoCode, EPERM)
    }

    // MARK: - 2. Port Conflict Causes & IPv4/IPv6 Deduplication Tests

    func testIPv4IPv6DeduplicationForSameProcess() throws {
        let v4 = ListeningPortEntry(
            port: 3000, pid: 7001, processName: "node", address: "127.0.0.1", gitRoot: "",
            ownedByCurrentUser: true, protocolType: "TCP", parentPID: 1000, parentProcessName: "zsh"
        )
        let v6 = ListeningPortEntry(
            port: 3000, pid: 7001, processName: "node", address: "[::1]", gitRoot: "",
            ownedByCurrentUser: true, protocolType: "TCP", parentPID: 1000, parentProcessName: "zsh"
        )
        let wildV4 = ListeningPortEntry(
            port: 8000, pid: 7002, processName: "python3", address: "0.0.0.0", gitRoot: "",
            ownedByCurrentUser: true, protocolType: "TCP"
        )
        let wildV6 = ListeningPortEntry(
            port: 8000, pid: 7002, processName: "python3", address: "[::]", gitRoot: "",
            ownedByCurrentUser: true, protocolType: "TCP"
        )

        let deduped = PortConflictAnalyzer.deduplicateListeningPorts([v4, v6, wildV4, wildV6])
        XCTAssertEqual(deduped.count, 2)

        let port3000 = try XCTUnwrap(deduped.first(where: { $0.port == 3000 }))
        XCTAssertEqual(port3000.addresses, ["127.0.0.1", "[::1]"])
        XCTAssertEqual(port3000.parentProcessName, "zsh")

        let port8000 = try XCTUnwrap(deduped.first(where: { $0.port == 8000 }))
        XCTAssertEqual(port8000.address, "*")
        XCTAssertEqual(port8000.addresses, ["*"])
    }

    func testPortConflictAnalyzerDetectsDualStackShadowingAndContainerLinks() {
        let hostV4 = ListeningPortEntry(
            port: 3000, pid: 8101, processName: "node", address: "127.0.0.1", gitRoot: "",
            ownedByCurrentUser: true, protocolType: "TCP", parentPID: 400, parentProcessName: "pnpm"
        )
        let hostV6 = ListeningPortEntry(
            port: 3000, pid: 8102, processName: "next-server", address: "[::1]", gitRoot: "",
            ownedByCurrentUser: true, protocolType: "TCP", parentPID: 401, parentProcessName: "tmux"
        )
        let hostPg = ListeningPortEntry(
            port: 5432, pid: 8201, processName: "postgres", address: "127.0.0.1", gitRoot: "",
            ownedByCurrentUser: true, protocolType: "TCP", parentPID: 1, parentProcessName: "launchd"
        )
        let orbProxy = ListeningPortEntry(
            port: 6379, pid: 8301, processName: "orbstack", address: "127.0.0.1", gitRoot: "",
            ownedByCurrentUser: true, protocolType: "TCP"
        )

        let pgContainer = DockerContainerInfo(
            id: "aaa111222333444", shortID: "aaa111222333", name: "app-postgres", image: "postgres:16",
            state: "running", status: "Up 2 hours", composeProject: "webapp", composeService: "db",
            ports: [DockerPortMapping(privatePort: 5432, publicPort: 5432, type: "tcp", ip: "0.0.0.0")],
            createdAt: Date()
        )
        let redisContainer = DockerContainerInfo(
            id: "bbb111222333444", shortID: "bbb111222333", name: "app-redis", image: "redis:7",
            state: "running", status: "Up 2 hours", composeProject: "webapp", composeService: "cache",
            ports: [DockerPortMapping(privatePort: 6379, publicPort: 6379, type: "tcp", ip: "0.0.0.0")],
            createdAt: Date()
        )

        let groups = PortConflictAnalyzer.analyze(
            ports: [hostV4, hostV6, hostPg, orbProxy],
            containers: [pgContainer, redisContainer]
        )

        let g3000 = groups.first(where: { $0.port == 3000 })
        XCTAssertEqual(g3000?.hasConflict, true)
        XCTAssertEqual(g3000?.isDualStackShadowing, true)
        XCTAssertEqual(g3000?.entries.count, 2)
        XCTAssertEqual(g3000?.entries.first?.parentProcessName, "pnpm")

        let g5432 = groups.first(where: { $0.port == 5432 })
        XCTAssertEqual(g5432?.hasConflict, true, "호스트 postgres와 실행 중인 Docker postgres 컨테이너 충돌 감지")
        XCTAssertEqual(g5432?.linkedContainers.first?.containerName, "app-postgres")

        let g6379 = groups.first(where: { $0.port == 6379 })
        XCTAssertEqual(g6379?.hasConflict, false, "OrbStack 프록시와 Docker 컨테이너는 정상 매핑")
        XCTAssertEqual(g6379?.linkedContainers.first?.containerName, "app-redis")
    }

    // MARK: - 3. Fragmented Docker Multiplexed Logs, UTF-8 Boundaries & Memory Caps

    func testDockerLogDecoderHandlesFragmentedFramesAndSplitUTF8() {
        func makeFrame(stream: UInt8, payload: Data) -> Data {
            var frame = Data([stream, 0, 0, 0])
            var len = UInt32(payload.count).bigEndian
            withUnsafeBytes(of: &len) { frame.append(contentsOf: $0) }
            frame.append(payload)
            return frame
        }

        let korean = "한글 로그 스트림 테스트 완료\n"
        let koreanBytes = Data(korean.utf8)
        // Split right inside a 3-byte Korean UTF-8 character!
        let splitIndex = 4
        let frame1 = makeFrame(stream: 1, payload: koreanBytes.subdata(in: 0..<splitIndex))
        let frame2 = makeFrame(stream: 1, payload: koreanBytes.subdata(in: splitIndex..<koreanBytes.count))
        let errFrame = makeFrame(stream: 2, payload: Data("경고: 포트 3000 충돌\n".utf8))

        var combined = Data()
        combined.append(frame1)
        combined.append(frame2)
        combined.append(errFrame)

        // Feed 3 bytes at a time to stress-test header + payload + UTF-8 fragmentation
        var decoder = DockerLogStreamDecoder()
        var decoded: [DockerLogLine] = []
        var offset = 0
        while offset < combined.count {
            let end = min(combined.count, offset + 3)
            decoded.append(contentsOf: decoder.feed(combined.subdata(in: offset..<end)))
            offset = end
        }
        decoded.append(contentsOf: decoder.finish())

        XCTAssertEqual(decoded.count, 2)
        XCTAssertEqual(decoded[0].stream, .stdout)
        XCTAssertEqual(decoded[0].text, "한글 로그 스트림 테스트 완료")
        XCTAssertFalse(decoded[0].text.contains("\u{FFFD}"))
        XCTAssertEqual(decoded[1].stream, .stderr)
        XCTAssertEqual(decoded[1].text, "경고: 포트 3000 충돌")
    }

    func testIncrementalChunkedDecoderAndLogBufferCaps() {
        var chunker = IncrementalChunkedDecoder()
        let raw = "5\r\nHello\r\n7\r\n World!\r\n0\r\n\r\n"
        var out = Data()
        for byte in Data(raw.utf8) {
            out.append(chunker.feed(Data([byte])))
        }
        XCTAssertEqual(String(data: out, encoding: .utf8), "Hello World!")
        XCTAssertTrue(chunker.isFinished)

        // Bounded line count & byte cap
        var buffer = DockerLogBuffer(maxLines: 5, maxBytes: 80)
        for i in 1...10 {
            buffer.append([DockerLogLine(id: UInt64(i), stream: i % 2 == 0 ? .stderr : .stdout, text: "line-\(i)-payload-12345")])
        }
        XCTAssertLessThanOrEqual(buffer.lines.count, 5)
        XCTAssertLessThanOrEqual(buffer.currentBytes, 80)
        XCTAssertGreaterThan(buffer.droppedLineCount, 0)

        let errOnly = buffer.filtered(query: "", stream: .stderr)
        XCTAssertTrue(errOnly.allSatisfy { $0.stream == .stderr })
        let matched = buffer.filtered(query: "line-10", stream: nil)
        XCTAssertEqual(matched.count, 1)
    }

    func testLiveLogStreamOverLocalUnixSocketAndCleanDisconnect() throws {
        let sockPath = "/tmp/modiv-r17-log-\(UUID().uuidString.prefix(8)).sock"
        unlink(sockPath)
        defer { unlink(sockPath) }

        let serverFD = socket(AF_UNIX, SOCK_STREAM, 0)
        XCTAssertGreaterThanOrEqual(serverFD, 0)
        defer { close(serverFD) }

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: 104) { cstr in
                _ = strlcpy(cstr, sockPath, 104)
            }
        }
        let bindRes = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(serverFD, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        XCTAssertEqual(bindRes, 0)
        XCTAssertEqual(listen(serverFD, 2), 0)

        func frame(_ stream: UInt8, _ text: String) -> Data {
            let p = Data(text.utf8)
            var d = Data([stream, 0, 0, 0])
            var n = UInt32(p.count).bigEndian
            withUnsafeBytes(of: &n) { d.append(contentsOf: $0) }
            d.append(p)
            return d
        }
        let f1 = frame(1, "server booted on :3000\n")
        let f2 = frame(2, "한글 stderr 메시지\n")
        let header = "HTTP/1.1 200 OK\r\nContent-Type: application/vnd.docker.raw-stream\r\nTransfer-Encoding: chunked\r\n\r\n"

        let serverDone = expectation(description: "mock server saw disconnect")
        DispatchQueue.global(qos: .userInitiated).async {
            let clientFD = accept(serverFD, nil, nil)
            guard clientFD >= 0 else { return }
            defer {
                close(clientFD)
                serverDone.fulfill()
            }
            var reqBuf = [UInt8](repeating: 0, count: 1024)
            _ = read(clientFD, &reqBuf, reqBuf.count)

            func writeAll(_ data: Data) {
                data.withUnsafeBytes { raw in
                    guard let base = raw.baseAddress else { return }
                    _ = write(clientFD, base, data.count)
                }
            }
            writeAll(Data(header.utf8))
            writeAll(Data("\(String(f1.count, radix: 16))\r\n".utf8))
            writeAll(f1)
            writeAll(Data("\r\n".utf8))
            writeAll(Data("\(String(f2.count, radix: 16))\r\n".utf8))
            writeAll(f2)
            writeAll(Data("\r\n".utf8))

            // Keep socket open until client disconnects (tests clean cancel)
            var pollBuf = [UInt8](repeating: 0, count: 16)
            _ = read(clientFD, &pollBuf, pollBuf.count)
        }

        let client = DockerSocketClient()
        client.setSocketOverride(sockPath)

        let receivedAll = expectation(description: "received 2 log lines")
        final class LineBox: @unchecked Sendable {
            private let lock = NSLock()
            private var items: [DockerLogLine] = []
            func append(_ lines: [DockerLogLine]) -> Int {
                lock.lock()
                items.append(contentsOf: lines)
                let c = items.count
                lock.unlock()
                return c
            }
            func snapshot() -> [DockerLogLine] {
                lock.lock()
                let copy = items
                lock.unlock()
                return copy
            }
        }
        let box = LineBox()

        let session = client.startLogStream(
            containerID: "mock1234567890",
            tail: 50,
            onLines: { lines in
                if box.append(lines) >= 2 {
                    receivedAll.fulfill()
                }
            },
            onStateChange: { _ in }
        )

        XCTAssertNotNil(session)
        wait(for: [receivedAll], timeout: 3.0)

        // Cancel stream -> must immediately disconnect local Unix socket
        session?.cancel()
        XCTAssertEqual(session?.isCancelled, true)
        wait(for: [serverDone], timeout: 3.0)

        let lines = box.snapshot()
        XCTAssertEqual(lines.count, 2)
        XCTAssertEqual(lines[0].text, "server booted on :3000")
        XCTAssertEqual(lines[1].stream, .stderr)
        XCTAssertEqual(lines[1].text, "한글 stderr 메시지")
    }

    // MARK: - 4. Legacy JSON Decode Compatibility Test

    func testLegacyListeningPortEntryJSONDecodesCleanly() throws {
        let legacyJSON = """
        {
          "pid": 12345,
          "processName": "node",
          "protocolType": "TCP",
          "address": "127.0.0.1",
          "port": 3000,
          "ownedByCurrentUser": true,
          "cwd": "/Users/dev/app",
          "gitRoot": "app",
          "gitBranch": "main",
          "gitDirtyCount": 2,
          "runtime": "Node.js",
          "memoryBytes": 1048576
        }
        """
        let entry = try JSONDecoder().decode(ListeningPortEntry.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(entry.pid, 12345)
        XCTAssertEqual(entry.port, 3000)
        XCTAssertEqual(entry.execPath, "")
        XCTAssertEqual(entry.startTimeSec, 0)
        XCTAssertEqual(entry.parentPID, 0)
        XCTAssertEqual(entry.parentProcessName, "")
        XCTAssertEqual(entry.addresses, ["127.0.0.1"])
    }

    // MARK: - 5. Headless Lifecycle Test (No SwiftUI View)

    @MainActor
    func testHeadlessDevOpsLifecycleWithoutView() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("modiv-r17-headless-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let host = try PluginHost(vaultRootURL: tmpDir)

        // Persist and read DevOps preferences without any view
        try host.vault.setKV(
            pluginID: FlagshipCatalog.devportsID,
            key: "watched_git_repos_json",
            value: "[\"/tmp/sample-repo\"]"
        )
        let stored = try host.vault.getKV(pluginID: FlagshipCatalog.devportsID, key: "watched_git_repos_json")
        XCTAssertEqual(stored, "[\"/tmp/sample-repo\"]")

        // Verify DockerSocketClient gracefully reports offline for nonexistent socket path
        let client = DockerSocketClient()
        client.setSocketOverride(tmpDir.appendingPathComponent("missing.sock").path)
        let snap = client.snapshot()
        XCTAssertFalse(snap.isReachable)
        XCTAssertNil(client.startLogStream(containerID: "abc", tail: 10, onLines: { _ in }, onStateChange: { _ in }))
    }

    // MARK: - 6. 10-Language Localization Completeness Test

    func testDevOps10LanguageLocalizationCompleteness() {
        let baseKeys = Set(L10nDevOpsTables.enTable.keys)
        XCTAssertGreaterThanOrEqual(baseKeys.count, 90)

        for lang in ResolvedLanguage.allCases {
            let table = L10nDevOpsTables.table(for: lang)
            XCTAssertEqual(
                Set(table.keys),
                baseKeys,
                "언어 \(lang.rawValue)의 DevOps 키 집합이 enTable과 다릅니다."
            )
            for (k, v) in table {
                XCTAssertFalse(v.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "빈 번역: \(lang.rawValue) \(k)")
                XCTAssertEqual(L10n.t(k, lang: lang), v, "L10n.t 라우팅 누락: \(lang.rawValue) \(k)")
            }
        }
    }
}
