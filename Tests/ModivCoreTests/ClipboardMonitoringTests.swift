import XCTest
@testable import ModivBrokers

final class ClipboardMonitoringTests: XCTestCase {
    func testConsentPauseResumeAndStaleCallbacks() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let broker = ClipboardProBroker(keyProvider: { _ in Data(repeating: 7, count: 32) },
                                        vaultDataURL: root.appendingPathComponent("data"),
                                        vaultCacheURL: root.appendingPathComponent("cache"))
        var count = 1, reads = 0, counterReads = 0, timers = 0
        var permitted = false
        var fire: () -> Void = {}
        let input = ClipboardProBroker.MonitorInput(changeCount: { counterReads += 1; return count },
            capture: { [weak broker] in reads += 1; _ = broker?.ingestText("copy-\(count)") },
            schedule: { tick in timers += 1; fire = tick; return { timers -= 1 } })
        func start() { broker.startMonitoring(vaultRoot: root, permitted: { permitted }, input: input) }
        start()
        XCTAssertEqual(counterReads, 0)
        XCTAssertEqual(timers, 0)
        permitted = true
        start()
        start()
        fire()
        XCTAssertEqual(timers, 1)
        XCTAssertEqual(reads, 0)
        count += 1
        fire()
        fire()
        XCTAssertEqual(reads, 1)
        let stale = fire
        broker.stopMonitoring()
        XCTAssertEqual(timers, 0)
        count += 1
        stale()
        start()
        fire()
        XCTAssertEqual(reads, 1)
        count += 1
        stale()
        XCTAssertEqual(reads, 1)
        fire()
        permitted = false
        count += 1
        fire()
        XCTAssertEqual(reads, 2)
        XCTAssertEqual(Set(broker.search().entries.map(\.text)), ["copy-2", "copy-4"])
        broker.teardown()
    }
    func testStopWaitsForInFlightCaptureBeforeAcknowledgement() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let broker = ClipboardProBroker(keyProvider: { _ in Data(repeating: 7, count: 32) },
                                        vaultDataURL: root.appendingPathComponent("data"),
                                        vaultCacheURL: root.appendingPathComponent("cache"))
        let entered = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0)
        let finished = DispatchSemaphore(value: 0), stopStarted = DispatchSemaphore(value: 0)
        let stateLock = NSLock()
        var completedCapture = false, acknowledgedAfterCapture = false
        var count = 1
        var fire: () -> Void = {}
        let input = ClipboardProBroker.MonitorInput(changeCount: { count }, capture: {
            entered.signal()
            release.wait()
            stateLock.lock()
            completedCapture = true
            stateLock.unlock()
        }, schedule: { callback in fire = callback; return {} })
        broker.startMonitoring(vaultRoot: root, permitted: { true }, input: input)
        count = 2
        DispatchQueue.global().async { fire() }
        XCTAssertEqual(entered.wait(timeout: .now() + 5), .success)
        DispatchQueue.global().async {
            stopStarted.signal()
            broker.stopMonitoring()
            stateLock.lock()
            acknowledgedAfterCapture = completedCapture
            stateLock.unlock()
            finished.signal()
        }
        XCTAssertEqual(stopStarted.wait(timeout: .now() + 5), .success)
        release.signal()
        XCTAssertEqual(finished.wait(timeout: .now() + 5), .success)
        stateLock.lock()
        let observed = acknowledgedAfterCapture
        stateLock.unlock()
        XCTAssertTrue(observed)
        XCTAssertFalse(broker.isMonitoringActive)
    }

}
