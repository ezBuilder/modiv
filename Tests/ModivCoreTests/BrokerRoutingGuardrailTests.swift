import Foundation
import XCTest

final class BrokerRoutingGuardrailTests: XCTestCase {
    func testMigratedUIOperationsDoNotCallBrokersDirectly() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let ui = root.appendingPathComponent("Sources/Modiv", isDirectory: true)
        let forbidden = ["selectInputSource", "setOutputVolume", "setInputVolume", "toggleMute", "toggleInputMute", "setDefaultDevice", "scanActiveConnections", "trashDeveloperCaches", "scanReclaimableJunk"]
        let enumerator = try XCTUnwrap(FileManager.default.enumerator(at: ui, includingPropertiesForKeys: nil))
        var violations = [String]()
        for case let url as URL in enumerator where url.pathExtension == "swift" {
            let source = try String(contentsOf: url, encoding: .utf8)
            for method in forbidden {
                if source.range(of: #"\.\s*"# + method + #"\s*\("#, options: .regularExpression) != nil {
                    violations.append("\(url.lastPathComponent): \(method)")
                }
            }
        }
        XCTAssertTrue(violations.isEmpty, violations.joined(separator: ", "))
    }
}
