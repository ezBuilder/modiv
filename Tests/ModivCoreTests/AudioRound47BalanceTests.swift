import Foundation
@testable import ModivBrokers
@testable import ModivCore
import XCTest

final class AudioRound47BalanceTests: XCTestCase {
    func testBalanceGainsMathAndClamping() {
        let center = AudioProcessTapEngine.balanceGains(for: 0.0, channelCount: 2)
        XCTAssertEqual(center.left, 1.0)
        XCTAssertEqual(center.right, 1.0)

        let fullLeft = AudioProcessTapEngine.balanceGains(for: -1.0, channelCount: 2)
        XCTAssertEqual(fullLeft.left, 1.0, accuracy: 0.0001)
        XCTAssertEqual(fullLeft.right, 0.0, accuracy: 0.0001)

        let halfLeft = AudioProcessTapEngine.balanceGains(for: -0.5, channelCount: 2)
        XCTAssertEqual(halfLeft.left, 1.0, accuracy: 0.0001)
        XCTAssertEqual(halfLeft.right, 0.5, accuracy: 0.0001)

        let fullRight = AudioProcessTapEngine.balanceGains(for: 1.0, channelCount: 2)
        XCTAssertEqual(fullRight.left, 0.0, accuracy: 0.0001)
        XCTAssertEqual(fullRight.right, 1.0, accuracy: 0.0001)

        let halfRight = AudioProcessTapEngine.balanceGains(for: 0.4, channelCount: 2)
        XCTAssertEqual(halfRight.left, 0.6, accuracy: 0.0001)
        XCTAssertEqual(halfRight.right, 1.0, accuracy: 0.0001)

        XCTAssertEqual(AudioProcessTapEngine.clampBalance(-2.5), -1.0)
        XCTAssertEqual(AudioProcessTapEngine.clampBalance(2.5), 1.0)
        XCTAssertEqual(AudioProcessTapEngine.clampBalance(.nan), 0.0)
        XCTAssertEqual(AudioProcessTapEngine.clampBalance(.infinity), 0.0)
        XCTAssertEqual(AudioProcessTapEngine.clampBalance(-.infinity), 0.0)
    }

    func testCenterBalanceIsBitIdentical() {
        let originalLeft: [Float] = [0.0, -0.0, 0.25, -0.75, Float.leastNonzeroMagnitude, 1.0]
        let originalRight: [Float] = [-0.5, 0.125, -0.0, 0.0, -Float.leastNonzeroMagnitude, -1.0]
        var left = originalLeft
        var right = originalRight

        left.withUnsafeMutableBufferPointer { lBuf in
            right.withUnsafeMutableBufferPointer { rBuf in
                AudioProcessTapEngine.applyBalance(
                    0.0,
                    toStereoBuffers: lBuf.baseAddress!,
                    right: rBuf.baseAddress!,
                    frameCount: lBuf.count,
                    channelCount: 2
                )
            }
        }

        for i in 0..<originalLeft.count {
            XCTAssertEqual(left[i].bitPattern, originalLeft[i].bitPattern)
            XCTAssertEqual(right[i].bitPattern, originalRight[i].bitPattern)
        }
    }

    func testStereoBalanceAttenuation() {
        var left: [Float] = [1.0, -0.8, 0.5]
        var right: [Float] = [1.0, -0.8, 0.5]
        left.withUnsafeMutableBufferPointer { lBuf in
            right.withUnsafeMutableBufferPointer { rBuf in
                AudioProcessTapEngine.applyBalance(
                    0.5,
                    toStereoBuffers: lBuf.baseAddress!,
                    right: rBuf.baseAddress!,
                    frameCount: lBuf.count,
                    channelCount: 2
                )
            }
        }
        XCTAssertEqual(left[0], 0.5, accuracy: 0.0001)
        XCTAssertEqual(left[1], -0.4, accuracy: 0.0001)
        XCTAssertEqual(right[0], 1.0, accuracy: 0.0001)
        XCTAssertEqual(right[1], -0.8, accuracy: 0.0001)
    }

    func testMonoDeviceLeavesAudioUnchanged() {
        let monoGains = AudioProcessTapEngine.balanceGains(for: -0.9, channelCount: 1)
        XCTAssertEqual(monoGains.left, 1.0)
        XCTAssertEqual(monoGains.right, 1.0)
        XCTAssertEqual(AudioProcessTapEngine.effectivePan(for: 0.75, channelCount: 1), 0.0)
        XCTAssertEqual(AudioProcessTapEngine.effectivePan(for: -0.75, channelCount: 0), 0.0)

        let original: [Float] = [0.5, -0.5, 0.25]
        var left = original
        var right = original
        left.withUnsafeMutableBufferPointer { lBuf in
            right.withUnsafeMutableBufferPointer { rBuf in
                AudioProcessTapEngine.applyBalance(
                    -1.0,
                    toStereoBuffers: lBuf.baseAddress!,
                    right: rBuf.baseAddress!,
                    frameCount: lBuf.count,
                    channelCount: 1
                )
            }
        }
        XCTAssertEqual(left.map(\.bitPattern), original.map(\.bitPattern))
        XCTAssertEqual(right.map(\.bitPattern), original.map(\.bitPattern))
    }

    func testAppMixRuleBalancePersistenceAndLegacyDecode() throws {
        let engine = AudioProcessTapEngine()
        engine.setAppBalance(pid: 88881, bundleID: "com.example.music", balance: -0.65)
        XCTAssertEqual(engine.rule(for: "com.example.music").balance, -0.65, accuracy: 0.0001)

        let exported = engine.exportMixRules()
        let data = try JSONEncoder().encode(exported)
        let restoredEngine = AudioProcessTapEngine()
        restoredEngine.importMixRules(try JSONDecoder().decode([AppMixRule].self, from: data))
        XCTAssertEqual(restoredEngine.rule(for: "com.example.music").balance, -0.65, accuracy: 0.0001)

        let legacyJSON = #"[{"bundleID":"com.example.legacy","volume":0.8,"isMuted":false}]"#
        let legacy = try JSONDecoder().decode([AppMixRule].self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(legacy.first?.balance, 0.0)
    }

    func testQuickConfigSaveAndRestorePreservesBalance() throws {
        let state = AudioSystemState(
            appMixRules: [AppMixRule(bundleID: "com.spotify.client", volume: 1.0, isMuted: false, balance: 0.35)]
        )
        let config = AudioQuickConfig.capture(name: "Headphones", from: state)
        let data = try JSONEncoder().encode(config)
        let decoded = try JSONDecoder().decode(AudioQuickConfig.self, from: data)
        XCTAssertEqual(try XCTUnwrap(decoded.appMixRules.first).balance, 0.35, accuracy: 0.0001)
    }
}
