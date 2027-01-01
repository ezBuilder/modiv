import XCTest
@testable import ModivCore

final class BundleExchangeTests: XCTestCase {
    func testRealSwapRecoveryAndHealth() throws {
        let fm = FileManager.default
        for _ in 0..<20 {
            let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? fm.removeItem(at: root) }
            let live = root.appendingPathComponent("Live.app")
            let staged = root.appendingPathComponent("Candidate.app")
            for (url, version) in [(live, "1.0.0"), (staged, "2.0.0")] {
                try fm.createDirectory(at: url.appendingPathComponent("Contents"), withIntermediateDirectories: true)
                try PropertyListEncoder().encode(["CFBundleShortVersionString": version])
                    .write(to: url.appendingPathComponent("Contents/Info.plist"))
            }
            func version(_ url: URL) throws -> String {
                let bytes = try Data(contentsOf: url.appendingPathComponent("Contents/Info.plist"))
                return try PropertyListDecoder().decode([String: String].self, from: bytes)["CFBundleShortVersionString"] ?? ""
            }
            let tx = BundleExchange(live: live, staged: staged, inspect: version)
            XCTAssertThrowsError(try tx.stage(expected: "3.0.0"))
            try tx.stage(expected: "2.0.0")
            try tx.recover()
            XCTAssertEqual(try version(live), "1.0.0")
            try tx.stage(expected: "2.0.0")
            try tx.exchange(live, staged)
            try BundleExchange(live: live, staged: staged, inspect: version).recover()
            XCTAssertEqual(try version(live), "1.0.0")
            try tx.stage(expected: "2.0.0")
            XCTAssertThrowsError(try tx.activate { _ in false })
            XCTAssertEqual(try version(live), "1.0.0")
            try tx.stage(expected: "2.0.0")
            var broken = tx
            var calls = 0
            broken.exchange = { a, b in
                calls += 1
                if calls == 2 { throw BundleExchange.Failure.swap(5) }
                try tx.exchange(a, b)
            }
            XCTAssertThrowsError(try broken.activate { _ in throw BundleExchange.Failure.unhealthy })
            XCTAssertEqual(try version(staged), "1.0.0")
            try tx.recover()
            try tx.stage(expected: "2.0.0")
            try tx.activate { try version($0) == "2.0.0" }
            try tx.recover()
            XCTAssertEqual(try version(live), "2.0.0")
            XCTAssertEqual(try version(staged), "1.0.0")
            XCTAssertThrowsError(try tx.stage(expected: "1.0.0"))
        }
    }
}
