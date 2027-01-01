import Foundation
import XCTest
@testable import ModivCore

private final class RecordingURLProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    private static var recorded: [URLRequest] = []
    private static var hold = false
    private static var started: (@Sendable () -> Void)?
    private static var stopped: (@Sendable () -> Void)?

    static func reset(hold: Bool = false, started: (@Sendable () -> Void)? = nil,
                      stopped: (@Sendable () -> Void)? = nil) {
        lock.lock()
        recorded = []
        self.hold = hold
        self.started = started
        self.stopped = stopped
        lock.unlock()
    }

    static func requests() -> [URLRequest] {
        lock.lock(); defer { lock.unlock() }; return recorded
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lock.lock()
        Self.recorded.append(request)
        let hold = Self.hold
        let started = Self.started
        Self.lock.unlock()
        started?()
        guard !hold, let url = request.url,
              let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil) else { return }
        let body = url == ModivCommunityConfig.repoAPIURL ? #"{"stargazers_count":7}"#
            : (url.path.hasSuffix("/api/v1/plugins") ? "[]" : "{}")
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {
        Self.lock.lock(); let stopped = Self.stopped; Self.lock.unlock()
        stopped?()
    }
}

@MainActor
final class OutboundRequestCoordinatorTests: XCTestCase {
    private func client() -> ModivCommunityClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [RecordingURLProtocol.self]
        return ModivCommunityClient(session: URLSession(configuration: configuration))
    }

    private func scheduleCommunity(_ coordinator: OutboundRequestCoordinator,
                                   client: ModivCommunityClient, manual: Bool = false) {
        coordinator.run(scope: .community, userInitiated: manual) {
            async let announcements = client.fetchAnnouncements()
            async let stars = client.fetchGitHubStarCount()
            _ = await (announcements, stars)
        }
    }

    private func scheduleUpdate(_ coordinator: OutboundRequestCoordinator,
                                client: ModivCommunityClient, manual: Bool = false) {
        coordinator.run(scope: .appUpdates, userInitiated: manual) {
            _ = await client.checkLatestAppRelease()
        }
    }

    func testFreshLaunchAppearancesManualChecksAndSeparateConsent() async {
        let coordinator = OutboundRequestCoordinator()
        let client = client()
        RecordingURLProtocol.reset()
        for _ in 0..<3 {
            scheduleCommunity(coordinator, client: client)
            scheduleUpdate(coordinator, client: client)
            coordinator.run(scope: .moduleUpdates) {
                _ = await client.fetchGitHubStarCount()
            }
        }
        await coordinator.waitForIdle()
        XCTAssertTrue(RecordingURLProtocol.requests().isEmpty)

        coordinator.setEnabled(true, for: .community)
        scheduleCommunity(coordinator, client: client)
        await coordinator.waitForIdle()
        let community = RecordingURLProtocol.requests()
        XCTAssertEqual(Set(community.compactMap(\.url)),
                       Set([ModivCommunityConfig.announcementsRawURL, ModivCommunityConfig.repoAPIURL]))
        XCTAssertTrue(community.allSatisfy { ($0.httpMethod ?? "GET") == "GET" && $0.httpBody == nil })
        XCTAssertFalse(coordinator.isEnabled(.appUpdates))
        XCTAssertFalse(coordinator.isEnabled(.moduleUpdates))

        RecordingURLProtocol.reset()
        scheduleUpdate(coordinator, client: client, manual: true)
        await coordinator.waitForIdle()
        XCTAssertEqual(RecordingURLProtocol.requests().compactMap(\.url), [ModivCommunityConfig.latestReleaseAPIURL])
        XCTAssertFalse(coordinator.isEnabled(.appUpdates))

        RecordingURLProtocol.reset()
        coordinator.setEnabled(false, for: .community)
        coordinator.setEnabled(true, for: .appUpdates)
        scheduleCommunity(coordinator, client: client)
        scheduleUpdate(coordinator, client: client)
        await coordinator.waitForIdle()
        XCTAssertEqual(RecordingURLProtocol.requests().compactMap(\.url), [ModivCommunityConfig.latestReleaseAPIURL])
    }

    func testModuleRegistryRequiresItsOwnConsent() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [RecordingURLProtocol.self]
        let base = URL(string: "https://registry.example.test")!
        let marketplace = try MarketplaceClient(vaultRootURL: root, remoteRegistryURL: base,
                                                session: URLSession(configuration: configuration))
        let coordinator = OutboundRequestCoordinator()
        RecordingURLProtocol.reset()
        coordinator.run(scope: .moduleUpdates) {
            _ = try? await marketplace.fetchRemoteEntries()
        }
        await coordinator.waitForIdle()
        XCTAssertTrue(RecordingURLProtocol.requests().isEmpty)
        coordinator.setEnabled(true, for: .moduleUpdates)
        coordinator.run(scope: .moduleUpdates) {
            _ = try? await marketplace.fetchRemoteEntries()
        }
        await coordinator.waitForIdle()
        XCTAssertEqual(RecordingURLProtocol.requests().compactMap(\.url),
                       [base.appendingPathComponent("api/v1/plugins")])
        coordinator.setEnabled(false, for: .moduleUpdates)
        RecordingURLProtocol.reset()
        coordinator.run(scope: .moduleUpdates) {
            _ = try? await marketplace.fetchRemoteEntries()
        }
        await coordinator.waitForIdle()
        XCTAssertTrue(RecordingURLProtocol.requests().isEmpty)
    }

    func testRevocationCancelsInFlightTransport() async {
        let started = expectation(description: "request starts")
        let stopped = expectation(description: "request cancelled")
        RecordingURLProtocol.reset(hold: true, started: { started.fulfill() }, stopped: { stopped.fulfill() })
        let coordinator = OutboundRequestCoordinator()
        let client = client()
        coordinator.setEnabled(true, for: .appUpdates)
        scheduleUpdate(coordinator, client: client)
        await fulfillment(of: [started], timeout: 3)
        coordinator.setEnabled(false, for: .appUpdates)
        await fulfillment(of: [stopped], timeout: 3)
        XCTAssertFalse(coordinator.isEnabled(.appUpdates))
        XCTAssertEqual(RecordingURLProtocol.requests().count, 1)
        RecordingURLProtocol.reset()
    }
}
