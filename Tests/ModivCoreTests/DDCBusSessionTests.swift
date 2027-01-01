import Foundation
import XCTest
@testable import ModivBrokers

final class DDCBusSessionTests: XCTestCase {
    private final class FakeBus {
        var clock: TimeInterval = 0
        var writes = 0
        var reads = 0
        var writeResults: [Bool] = []
        var callDuration: TimeInterval = 0.005
        var reply: Data? = Data([1])

        func session() -> DDCBusSession {
            var bus = DDCBusSession(
                write: { _ in
                    self.clock += self.callDuration
                    defer { self.writes += 1 }
                    return self.writes < self.writeResults.count ? self.writeResults[self.writes] : true
                },
                read: { _ in
                    self.clock += self.callDuration
                    self.reads += 1
                    return self.reply
                }
            )
            bus.now = { self.clock }
            bus.pause = { _ in }
            return bus
        }
    }

    private func query(_ bus: inout DDCBusSession, attempts: Int = 3) -> Int? {
        bus.query(Data([0]), attempts: attempts, isUnsupported: { $0.first == 9 }, parse: { $0.first == 1 ? 42 : nil })
    }

    func testStalledWriteEndsWholeConversationAfterOneCall() {
        let fake = FakeBus()
        fake.callDuration = 12
        fake.writeResults = Array(repeating: false, count: 20)
        var bus = fake.session()
        for _ in 0..<10 { XCTAssertNil(query(&bus)) }
        XCTAssertFalse(bus.send(Data([0]), attempts: 3))
        XCTAssertTrue(bus.isUnresponsive)
        XCTAssertEqual(fake.writes, 1)
        XCTAssertEqual(fake.reads, 0)
    }

    func testStalledReadStopsRetrying() {
        let fake = FakeBus()
        fake.callDuration = 12
        fake.reply = nil
        var bus = fake.session()
        XCTAssertNil(query(&bus))
        XCTAssertTrue(bus.isUnresponsive)
        XCTAssertEqual(fake.reads, 1)
    }

    func testQuickFailureIsRetriedAndRecovers() {
        let fake = FakeBus()
        fake.writeResults = [false, false, true]
        var bus = fake.session()
        XCTAssertEqual(query(&bus), 42)
        XCTAssertFalse(bus.isUnresponsive)
        XCTAssertEqual(fake.writes, 3)
    }

    func testSlowSuccessAndUnsupportedReplyAreNotUnresponsive() {
        let fake = FakeBus()
        fake.callDuration = 2
        fake.reply = Data([9])
        var bus = fake.session()
        XCTAssertNil(query(&bus))
        XCTAssertFalse(bus.isUnresponsive)
        XCTAssertEqual(fake.writes, 1)
    }
}
