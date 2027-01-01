import Darwin
import Foundation
import XCTest
@testable import ModivBrokers
@testable import ModivCore

final class DevOpsComposeProjectTests: XCTestCase {

    // MARK: - Filtering & Result Model

    func testComposeFilterExcludesOtherProjectsAndStandalone() {
        let now = Date(timeIntervalSince1970: 1_735_000_000)
        let containers: [DockerContainerInfo] = [
            DockerContainerInfo(
                id: "aaa1", shortID: "aaa1", name: "alpha-web", image: "nginx:alpine",
                state: "running", status: "Up 1 hour", composeProject: "alpha", composeService: "web",
                ports: [], createdAt: now
            ),
            DockerContainerInfo(
                id: "aaa2", shortID: "aaa2", name: "alpha-api", image: "node:22",
                state: "exited", status: "Exited (0)", composeProject: "alpha", composeService: "api",
                ports: [], createdAt: now
            ),
            DockerContainerInfo(
                id: "aaa3", shortID: "aaa3", name: "alpha-extra-web", image: "nginx:alpine",
                state: "running", status: "Up 1 hour", composeProject: "alpha-extra", composeService: "web",
                ports: [], createdAt: now
            ),
            DockerContainerInfo(
                id: "bbb1", shortID: "bbb1", name: "beta-db", image: "postgres:16",
                state: "running", status: "Up 2 hours", composeProject: "beta", composeService: "db",
                ports: [], createdAt: now
            ),
            DockerContainerInfo(
                id: "sss1", shortID: "sss1", name: "standalone-redis", image: "redis:7",
                state: "running", status: "Up 3 hours", composeProject: nil, composeService: nil,
                ports: [], createdAt: now
            )
        ]

        let alpha = DockerSocketClient.containers(inComposeProject: "alpha", from: containers)
        XCTAssertEqual(alpha.map(\.name), ["alpha-api", "alpha-web"])

        let empty = DockerSocketClient.containers(inComposeProject: "", from: containers)
        XCTAssertTrue(empty.isEmpty)

        let missing = DockerSocketClient.containers(inComposeProject: "gamma", from: containers)
        XCTAssertTrue(missing.isEmpty)
    }

    func testComposeActionResultMetrics() {
        let partial = DockerComposeActionResult(
            projectName: "alpha",
            action: .stop,
            outcomes: [
                DockerComposeContainerOutcome(
                    containerID: "1",
                    containerName: "alpha-api",
                    result: DockerActionResult(ok: true, statusCode: 204, message: "ok")
                ),
                DockerComposeContainerOutcome(
                    containerID: "2",
                    containerName: "alpha-db",
                    result: DockerActionResult(ok: false, statusCode: 500, message: "stop_failed")
                )
            ]
        )

        XCTAssertEqual(partial.totalCount, 2)
        XCTAssertEqual(partial.succeededCount, 1)
        XCTAssertEqual(partial.failedCount, 1)
        XCTAssertFalse(partial.allSucceeded)
        XCTAssertTrue(partial.isPartialFailure)
        XCTAssertEqual(partial.failedOutcomes.map(\.containerName), ["alpha-db"])

        let fullSuccess = DockerComposeActionResult(
            projectName: "alpha",
            action: .start,
            outcomes: [
                DockerComposeContainerOutcome(
                    containerID: "1",
                    containerName: "alpha-api",
                    result: DockerActionResult(ok: true, statusCode: 204, message: "ok")
                )
            ]
        )
        XCTAssertTrue(fullSuccess.allSucceeded)
        XCTAssertFalse(fullSuccess.isPartialFailure)
    }

    // MARK: - Mock AF_UNIX Socket Tests

    func testComposeStartStopRestartViaMockSocketNeverTouchesOtherProjects() throws {
        let containersJSON = """
        [
          {
            "Id": "alpha_api_id_01",
            "Names": ["/alpha-api"],
            "Image": "node:22-alpine",
            "State": "running",
            "Status": "Up 1 hour",
            "Created": 1735000000,
            "Labels": {"com.docker.compose.project": "alpha", "com.docker.compose.service": "api"}
          },
          {
            "Id": "alpha_db_id_02",
            "Names": ["/alpha-db"],
            "Image": "postgres:16",
            "State": "exited",
            "Status": "Exited (0) 5 minutes ago",
            "Created": 1735000000,
            "Labels": {"com.docker.compose.project": "alpha", "com.docker.compose.service": "db"}
          },
          {
            "Id": "beta_web_id_03",
            "Names": ["/beta-web"],
            "Image": "nginx:alpine",
            "State": "running",
            "Status": "Up 2 hours",
            "Created": 1735000000,
            "Labels": {"com.docker.compose.project": "beta", "com.docker.compose.service": "web"}
          },
          {
            "Id": "solo_redis_id_04",
            "Names": ["/solo-redis"],
            "Image": "redis:7",
            "State": "running",
            "Status": "Up 3 hours",
            "Created": 1735000000,
            "Labels": {}
          }
        ]
        """

        let server = try MockDockerUnixSocketServer { requestLine in
            if requestLine.hasPrefix("GET /containers/json?all=1") {
                return (200, "application/json", containersJSON)
            }
            if requestLine.hasPrefix("POST /containers/alpha_api_id_01/") ||
                requestLine.hasPrefix("POST /containers/alpha_db_id_02/") {
                return (204, "text/plain", "")
            }
            return (500, "text/plain", "unexpected_request:\(requestLine)")
        }
        defer { server.close() }

        let client = DockerSocketClient(overrideSocketPath: server.socketPath)

        let startResult = client.startComposeProject("alpha")
        XCTAssertTrue(startResult.allSucceeded)
        XCTAssertEqual(startResult.outcomes.map(\.containerName), ["alpha-api", "alpha-db"])

        let stopResult = client.stopComposeProject("alpha")
        XCTAssertTrue(stopResult.allSucceeded)
        XCTAssertEqual(stopResult.outcomes.map(\.containerName), ["alpha-api", "alpha-db"])

        let restartResult = client.restartComposeProject("alpha")
        XCTAssertTrue(restartResult.allSucceeded)
        XCTAssertEqual(restartResult.outcomes.map(\.containerName), ["alpha-api", "alpha-db"])

        server.waitForIdle()
        let requests = server.recordedRequestLines()
        let postRequests = requests.filter { $0.hasPrefix("POST ") }
        XCTAssertEqual(postRequests.count, 6)
        XCTAssertTrue(postRequests.contains { $0.hasPrefix("POST /containers/alpha_api_id_01/start ") })
        XCTAssertTrue(postRequests.contains { $0.hasPrefix("POST /containers/alpha_db_id_02/start ") })
        XCTAssertTrue(postRequests.contains { $0.hasPrefix("POST /containers/alpha_api_id_01/stop ") })
        XCTAssertTrue(postRequests.contains { $0.hasPrefix("POST /containers/alpha_db_id_02/stop ") })
        XCTAssertTrue(postRequests.contains { $0.hasPrefix("POST /containers/alpha_api_id_01/restart ") })
        XCTAssertTrue(postRequests.contains { $0.hasPrefix("POST /containers/alpha_db_id_02/restart ") })

        XCTAssertFalse(requests.contains { $0.contains("beta_web_id_03") })
        XCTAssertFalse(requests.contains { $0.contains("solo_redis_id_04") })
        XCTAssertFalse(requests.contains { $0.hasPrefix("DELETE ") })
    }

    func testComposePartialFailureReportsPerContainerHonestly() throws {
        let containersJSON = """
        [
          {
            "Id": "alpha_api_id_01",
            "Names": ["/alpha-api"],
            "Image": "node:22-alpine",
            "State": "running",
            "Status": "Up 1 hour",
            "Created": 1735000000,
            "Labels": {"com.docker.compose.project": "alpha", "com.docker.compose.service": "api"}
          },
          {
            "Id": "alpha_db_id_02",
            "Names": ["/alpha-db"],
            "Image": "postgres:16",
            "State": "running",
            "Status": "Up 1 hour",
            "Created": 1735000000,
            "Labels": {"com.docker.compose.project": "alpha", "com.docker.compose.service": "db"}
          }
        ]
        """

        let server = try MockDockerUnixSocketServer { requestLine in
            if requestLine.hasPrefix("GET /containers/json?all=1") {
                return (200, "application/json", containersJSON)
            }
            if requestLine.hasPrefix("POST /containers/alpha_api_id_01/stop") {
                return (204, "text/plain", "")
            }
            if requestLine.hasPrefix("POST /containers/alpha_db_id_02/stop") {
                return (500, "application/json", "{\"message\":\"daemon busy\"}")
            }
            return (404, "text/plain", "not_found")
        }
        defer { server.close() }

        let client = DockerSocketClient(overrideSocketPath: server.socketPath)
        let result = client.stopComposeProject("alpha")

        XCTAssertNil(result.errorMessage)
        XCTAssertEqual(result.totalCount, 2)
        XCTAssertEqual(result.succeededCount, 1)
        XCTAssertEqual(result.failedCount, 1)
        XCTAssertFalse(result.allSucceeded)
        XCTAssertTrue(result.isPartialFailure)

        XCTAssertEqual(result.outcomes[0].containerName, "alpha-api")
        XCTAssertTrue(result.outcomes[0].result.ok)
        XCTAssertEqual(result.outcomes[0].result.statusCode, 204)

        XCTAssertEqual(result.outcomes[1].containerName, "alpha-db")
        XCTAssertFalse(result.outcomes[1].result.ok)
        XCTAssertEqual(result.outcomes[1].result.statusCode, 500)
        XCTAssertTrue(result.outcomes[1].result.message.contains("daemon busy"))
    }

    func testComposeActionRejectsEmptyOrUnknownProject() throws {
        let containersJSON = """
        [
          {
            "Id": "beta_web_id_03",
            "Names": ["/beta-web"],
            "Image": "nginx:alpine",
            "State": "running",
            "Status": "Up 2 hours",
            "Created": 1735000000,
            "Labels": {"com.docker.compose.project": "beta", "com.docker.compose.service": "web"}
          }
        ]
        """

        let server = try MockDockerUnixSocketServer { requestLine in
            if requestLine.hasPrefix("GET /containers/json?all=1") {
                return (200, "application/json", containersJSON)
            }
            return (500, "text/plain", "should_not_mutate")
        }
        defer { server.close() }

        let client = DockerSocketClient(overrideSocketPath: server.socketPath)

        let emptyRes = client.stopComposeProject("   ")
        XCTAssertEqual(emptyRes.errorMessage, "invalid_project_name")
        XCTAssertTrue(emptyRes.outcomes.isEmpty)

        let missingRes = client.restartComposeProject("unknown-stack")
        XCTAssertEqual(missingRes.errorMessage, "project_not_found")
        XCTAssertTrue(missingRes.outcomes.isEmpty)

        server.waitForIdle()
        let requests = server.recordedRequestLines()
        XCTAssertFalse(requests.contains { $0.hasPrefix("POST ") })
    }

    // MARK: - Localization Tests

    func testComposeLocalizationKeysExistInAllTenLanguages() {
        let requiredKeys = [
            "devops.compose.confirm_stop_title",
            "devops.compose.confirm_restart_title",
            "devops.compose.confirm_message",
            "devops.compose.confirm_cancel",
            "devops.compose.result_all_ok",
            "devops.compose.result_partial",
            "devops.compose.result_failed",
            "devops.compose.result_header",
            "devops.compose.result_ok_label",
            "devops.compose.result_err_label",
            "devops.compose.busy"
        ]

        XCTAssertEqual(ResolvedLanguage.allCases.count, 10)
        for lang in ResolvedLanguage.allCases {
            let table = L10nDevOpsTables.table(for: lang)
            for key in requiredKeys {
                let value = table[key] ?? ""
                XCTAssertFalse(value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "Missing \(key) for \(lang)")
            }
        }
    }
}

// MARK: - Mock AF_UNIX HTTP Server

private final class MockDockerUnixSocketServer: @unchecked Sendable {
    let socketPath: String
    private let serverFD: Int32
    private let lock = NSLock()
    private var closed = false
    private var requests: [String] = []
    private let group = DispatchGroup()

    init(handler: @escaping @Sendable (String) -> (status: Int, contentType: String, body: String)) throws {
        let tempDir = FileManager.default.temporaryDirectory
        let path = tempDir.appendingPathComponent("modiv-compose-\(UUID().uuidString.prefix(8)).sock").path
        self.socketPath = path
        unlink(path)

        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw NSError(domain: "MockDockerUnixSocketServer", code: Int(errno))
        }
        self.serverFD = fd

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let utf8Path = Array(path.utf8)
        let cap = MemoryLayout.size(ofValue: addr.sun_path)
        withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
            ptr.withMemoryRebound(to: UInt8.self, capacity: cap) { buf in
                for i in 0..<utf8Path.count { buf[i] = utf8Path[i] }
                buf[utf8Path.count] = 0
            }
        }

        let bindRes = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bindRes == 0, Darwin.listen(fd, 8) == 0 else {
            Darwin.close(fd)
            unlink(path)
            throw NSError(domain: "MockDockerUnixSocketServer", code: Int(errno))
        }

        group.enter()
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            defer { self?.group.leave() }
            while let self, !self.isClosed() {
                let clientFD = Darwin.accept(self.serverFD, nil, nil)
                if clientFD < 0 {
                    if self.isClosed() { break }
                    continue
                }
                defer { Darwin.close(clientFD) }
                var reqBuf = [UInt8](repeating: 0, count: 4096)
                let n = Darwin.recv(clientFD, &reqBuf, reqBuf.count, 0)
                let rawReq = n > 0 ? (String(bytes: reqBuf.prefix(n), encoding: .utf8) ?? "") : ""
                let requestLine = rawReq.components(separatedBy: "\r\n").first ?? ""
                self.appendRequest(requestLine)

                let (status, contentType, body) = handler(requestLine)
                let bodyData = Data(body.utf8)
                let reason = status == 204 ? "No Content" : (status == 200 ? "OK" : "Error")
                let header = "HTTP/1.1 \(status) \(reason)\r\nContent-Type: \(contentType)\r\nContent-Length: \(bodyData.count)\r\nConnection: close\r\n\r\n"
                var resp = Data(header.utf8)
                resp.append(bodyData)
                resp.withUnsafeBytes { raw in
                    if let base = raw.baseAddress {
                        _ = Darwin.send(clientFD, base, resp.count, 0)
                    }
                }
            }
        }
    }

    private func isClosed() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return closed
    }

    private func appendRequest(_ line: String) {
        lock.lock()
        requests.append(line)
        lock.unlock()
    }

    func recordedRequestLines() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return requests
    }

    func waitForIdle() {
        Thread.sleep(forTimeInterval: 0.02)
    }

    func close() {
        lock.lock()
        if closed {
            lock.unlock()
            return
        }
        closed = true
        lock.unlock()
        _ = Darwin.shutdown(serverFD, SHUT_RDWR)
        _ = Darwin.close(serverFD)
        unlink(socketPath)
        _ = group.wait(timeout: .now() + 1.0)
    }
}
