import CoreFoundation
import Foundation
import XCTest
@testable import ModivBrokers

final class EventTapThreadTests: XCTestCase {
    private func makeSource() throws -> (CFMachPort, CFRunLoopSource) {
        let port = try XCTUnwrap(CFMachPortCreate(kCFAllocatorDefault, { _, _, _, _ in }, nil, nil))
        let source = try XCTUnwrap(CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0))
        return (port, source)
    }

    private func waitUntilFinished(_ thread: Thread) {
        let deadline = Date().addingTimeInterval(2)
        while !thread.isFinished && Date() < deadline { Thread.sleep(forTimeInterval: 0.005) }
        XCTAssertTrue(thread.isFinished)
    }

    /// 연속 재구성에서도 각 스레드는 자기 소스만 처리하고, 교체된 스레드는 끝나야 한다.
    func testRebuildNeverSharesSourceAndOldThreadExits() throws {
        let lock = NSLock()
        lock.lock() // 허브는 잠금을 쥔 채 스레드를 만든다.
        defer { lock.unlock() }

        for _ in 0..<50 {
            let (oldPort, oldSource) = try makeSource()
            let (newPort, newSource) = try makeSource()
            let old = EventTapThread(source: oldSource)
            old.stop(removing: oldSource)
            let new = EventTapThread(source: newSource)

            XCTAssertTrue(CFRunLoopContainsSource(new.runLoop, newSource, .commonModes))
            XCTAssertFalse(CFRunLoopContainsSource(old.runLoop, newSource, .commonModes))
            waitUntilFinished(old.thread)

            new.stop(removing: newSource)
            waitUntilFinished(new.thread)
            CFMachPortInvalidate(oldPort)
            CFMachPortInvalidate(newPort)
        }
    }
}
