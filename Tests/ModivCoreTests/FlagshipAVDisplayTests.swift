import CoreGraphics
import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers
import XCTest
@testable import ModivBrokers
@testable import ModivCore

final class FlagshipAVDisplayTests: XCTestCase {

    // MARK: - Synthetic Media Helpers

    private func makeTestCGImage(width: Int = 200, height: Int = 140, innerRect: CGRect? = nil) -> CGImage {
        let rgb = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: rgb,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        // Background fill (slate)
        ctx.setFillColor(CGColor(srgbRed: 0.94, green: 0.96, blue: 0.98, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))

        if let rect = innerRect {
            // Draw top-left oriented rect into CG bottom-left coordinates
            let cgRect = CGRect(
                x: rect.origin.x,
                y: CGFloat(height) - rect.origin.y - rect.height,
                width: rect.width,
                height: rect.height
            )
            ctx.setFillColor(CGColor(srgbRed: 0.05, green: 0.25, blue: 0.85, alpha: 1))
            ctx.fill(cgRect)
        } else {
            // Gradient + blocks to give realistic compression entropy
            for i in 0..<6 {
                let c = CGFloat(i) / 6.0
                ctx.setFillColor(CGColor(srgbRed: 0.1 + c * 0.7, green: 0.2 + c * 0.4, blue: 0.8 - c * 0.3, alpha: 1))
                ctx.fill(CGRect(x: i * (width / 6), y: 0, width: width / 6, height: height))
            }
        }
        return ctx.makeImage()!
    }

    private func makePNGData(_ image: CGImage) -> Data {
        VisionCaptureBroker.shared.encodePNG(image)!
    }

    private func makeSyntheticPDFData() -> Data {
        let out = NSMutableData()
        let consumer = CGDataConsumer(data: out as CFMutableData)!
        var box = CGRect(x: 0, y: 0, width: 300, height: 220)
        let ctx = CGContext(consumer: consumer, mediaBox: &box, nil)!
        ctx.beginPage(mediaBox: &box)
        ctx.draw(makeTestCGImage(width: 600, height: 440), in: box)
        ctx.endPage()
        ctx.closePDF()
        return out as Data
    }

    // MARK: - #4 VisionCaptureBroker Tests

    func testSampledColorFormatsAndOKLCHMath() {
        let cobalt = SampledColor.from(hex: "#0066EE")
        XCTAssertNotNil(cobalt)
        XCTAssertEqual(cobalt?.hexString, "#0066EE")
        XCTAssertEqual(cobalt?.rgbString, "rgb(0, 102, 238)")
        XCTAssertTrue(cobalt?.swiftUIString.hasPrefix("Color(red:") == true)
        XCTAssertTrue(cobalt?.oklchString.hasPrefix("oklch(") == true)

        let comp = cobalt!.oklchComponents
        XCTAssertGreaterThan(comp.l, 0.45)
        XCTAssertLessThan(comp.l, 0.70)
        XCTAssertGreaterThan(comp.c, 0.15)
        XCTAssertGreaterThan(comp.h, 240.0)
        XCTAssertLessThan(comp.h, 275.0)

        let white = SampledColor(r: 1, g: 1, b: 1)
        XCTAssertEqual(white.hexString, "#FFFFFF")
        XCTAssertEqual(white.oklchComponents.l, 1.0, accuracy: 0.01)
        XCTAssertLessThan(white.oklchComponents.c, 0.005)

        let res = VisionCaptureBroker.shared.execute(command: "capture.color_convert", arguments: ["hex": "#0066EE"])
        XCTAssertEqual(res["ok"] as? Bool, true)
        XCTAssertEqual(res["hex"] as? String, "#0066EE")
    }

    func testPixelEdgeRulerMeasuresExactBoxDistances() {
        // 200x140 canvas with contrasting blue box from x:40..<140, y:30..<100
        let box = CGRect(x: 40, y: 30, width: 100, height: 70)
        let img = makeTestCGImage(width: 200, height: 140, innerRect: box)

        // Probe inside the inner box at (80, 60)
        let m = VisionCaptureBroker.shared.measurePixelEdges(in: img, at: CGPoint(x: 80, y: 60), colorThreshold: 20)
        XCTAssertEqual(m.leftDistance, 40, accuracy: 2)
        XCTAssertEqual(m.rightDistance, 59, accuracy: 2)
        XCTAssertEqual(m.topDistance, 30, accuracy: 2)
        XCTAssertEqual(m.bottomDistance, 39, accuracy: 2)
        XCTAssertGreaterThan(m.horizontalSpan, 95)
        XCTAssertGreaterThan(m.verticalSpan, 65)
    }

    func testCoreImageRedactionAndPresentationComposite() {
        let img = makeTestCGImage(width: 180, height: 120)
        let redacted = VisionCaptureBroker.shared.renderRedactedImage(
            cgImage: img,
            pixelateRects: [CGRect(x: 10, y: 10, width: 60, height: 40)],
            blurRects: [CGRect(x: 90, y: 50, width: 60, height: 40)]
        )
        XCTAssertNotNil(redacted)
        XCTAssertEqual(redacted?.width, 180)
        XCTAssertEqual(redacted?.height, 120)

        let start = CGColor(srgbRed: 0, green: 0.4, blue: 0.93, alpha: 1)
        let end = CGColor(srgbRed: 0.31, green: 0.27, blue: 0.9, alpha: 1)
        let framed = VisionCaptureBroker.shared.renderPresentationComposite(
            cgImage: img,
            padding: 32,
            cornerRadius: 14,
            startColor: start,
            endColor: end
        )
        XCTAssertNotNil(framed)
        XCTAssertEqual(framed?.width, 180 + 64)
        XCTAssertEqual(framed?.height, 120 + 64)

        let ocr = VisionCaptureBroker.shared.recognize(cgImage: img, joinLines: true)
        XCTAssertNotNil(ocr.text)
    }

    // MARK: - #4 MediaOptimizerBroker Tests

    func testImageOptimizationStatsAndOneClickOriginalRestore() throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("modiv-mediaopt-\(UUID().uuidString)", isDirectory: true)
        let backupDir = tmp.appendingPathComponent("originals", isDirectory: true)
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmp) }

        let broker = MediaOptimizerBroker()
        let img = makeTestCGImage(width: 400, height: 300)
        let originalPNG = makePNGData(img)
        let fileURL = tmp.appendingPathComponent("sample.png")
        try originalPNG.write(to: fileURL)

        let result = broker.optimizeImageData(
            originalPNG,
            targetFormat: .jpeg,
            preset: .compact,
            stripMetadata: true,
            sourceName: "sample.png",
            outputPath: fileURL.path,
            backupDirectory: backupDir,
            origin: "manual"
        )
        XCTAssertNotNil(result)
        guard let res = result else { return }
        try res.data.write(to: fileURL, options: .atomic)
        XCTAssertEqual(res.format, .jpeg)
        XCTAssertLessThan(res.optimizedBytes, res.originalBytes)
        XCTAssertGreaterThan(res.savedBytes, 0)
        XCTAssertGreaterThan(res.savingsPercent, 0)

        let stats = broker.statsSnapshot()
        XCTAssertEqual(stats.totalItems, 1)
        XCTAssertEqual(stats.totalSavedBytes, Int64(res.savedBytes))

        // 1-Click Original Restore must restore exact original PNG bytes
        let restored = broker.restoreOriginal(recordID: res.record.id)
        XCTAssertTrue(restored)
        let restoredBytes = try Data(contentsOf: fileURL)
        XCTAssertEqual(restoredBytes, originalPNG)
        XCTAssertEqual(broker.statsSnapshot().totalItems, 0)
    }

    func testAnimatedGIFAndPDFOptimizationAndWatchFolderLifecycle() throws {
        let broker = MediaOptimizerBroker()
        let frames = [
            makeTestCGImage(width: 96, height: 72, innerRect: CGRect(x: 10, y: 10, width: 20, height: 20)),
            makeTestCGImage(width: 96, height: 72, innerRect: CGRect(x: 40, y: 20, width: 20, height: 20)),
            makeTestCGImage(width: 96, height: 72, innerRect: CGRect(x: 60, y: 30, width: 20, height: 20))
        ]
        let gif = broker.createAnimatedGIF(from: frames, frameDelay: 0.08)
        XCTAssertNotNil(gif)
        XCTAssertEqual(MediaFormat.detect(from: gif!), .gif)
        let src = CGImageSourceCreateWithData(gif! as CFData, nil)!
        XCTAssertEqual(CGImageSourceGetCount(src), 3)

        let pdfData = makeSyntheticPDFData()
        let pdfRes = broker.optimizePDFData(pdfData, preset: .compact, sourceName: "deck.pdf")
        XCTAssertNotNil(pdfRes)
        XCTAssertEqual(pdfRes?.format, .pdf)
        XCTAssertLessThanOrEqual(pdfRes!.optimizedBytes, pdfRes!.originalBytes)

        // FSEvents watch folder start/stop cleanliness
        let watchDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("modiv-watch-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: watchDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: watchDir) }

        XCTAssertTrue(broker.startWatchingFolder(watchDir, preset: .balanced))
        XCTAssertTrue(broker.isWatchingFolder)
        broker.stopWatchingFolder()
        XCTAssertFalse(broker.isWatchingFolder)
    }

    // MARK: - #6 DisplayDDCAdapter & DisplayBroker Tests

    func testDDCPacketCodecAndReplyChecksumValidation() {
        // VCP 0x10 Brightness = 80 (0x0050)
        let writePkt = DisplayDDCAdapter.buildWritePacket(vcp: .brightness, value: 80)
        XCTAssertEqual(writePkt.count, 6)
        XCTAssertEqual(writePkt[0], 0x84)
        XCTAssertEqual(writePkt[1], 0x03)
        XCTAssertEqual(writePkt[2], 0x10)
        XCTAssertEqual(writePkt[3], 0x00)
        XCTAssertEqual(writePkt[4], 0x50)
        let expectedWriteChk: UInt8 = 0x6E ^ 0x51 ^ 0x84 ^ 0x03 ^ 0x10 ^ 0x00 ^ 0x50
        XCTAssertEqual(writePkt[5], expectedWriteChk)

        // VCP 0x60 Input Source = USB-C (0x001B)
        let inputPkt = DisplayDDCAdapter.buildWritePacket(vcp: .inputSource, value: DisplayInputSource.usbC.rawValue)
        XCTAssertEqual(inputPkt[2], 0x60)
        XCTAssertEqual(inputPkt[4], 0x1B)

        // VCP 0x12 Contrast Read Request
        let readReq = DisplayDDCAdapter.buildReadRequestPacket(vcp: .contrast)
        XCTAssertEqual(readReq.count, 4)
        XCTAssertEqual(readReq[2], 0x12)

        // Valid 11-byte VCP reply: brightness max=100, current=65
        var replyBytes: [UInt8] = [0x6E, 0x88, 0x02, 0x00, 0x10, 0x00, 0x00, 0x64, 0x00, 0x41]
        let replyChk = DisplayDDCAdapter.computeChecksum(seed: 0x50, bytes: replyBytes)
        replyBytes.append(replyChk)

        let parsed = DisplayDDCAdapter.parseReadReply(Data(replyBytes), expectedVCP: .brightness)
        XCTAssertNotNil(parsed)
        XCTAssertEqual(parsed?.current, 65)
        XCTAssertEqual(parsed?.maximum, 100)
        XCTAssertEqual(parsed?.percentage, 65)

        // Corrupted checksum must be rejected
        replyBytes[10] ^= 0xFF
        XCTAssertNil(DisplayDDCAdapter.parseReadReply(Data(replyBytes), expectedVCP: .brightness))

        // Unsupported VCP reply (result byte == 0x01) must be rejected cleanly
        var unsupportedReply: [UInt8] = [0x6E, 0x88, 0x02, 0x01, 0x8D, 0x00, 0x00, 0x64, 0x00, 0x32]
        unsupportedReply.append(DisplayDDCAdapter.computeChecksum(seed: 0x50, bytes: unsupportedReply))
        XCTAssertNil(DisplayDDCAdapter.parseRawReadReply(Data(unsupportedReply), expectedCode: 0x8D))

        // Dell 0x1919 VCP 0x60 input source normalization to low byte 0x19 (.usbCAlt)
        XCTAssertEqual(DisplayInputSource.fromVCPValue(0x1919), .usbCAlt)
        XCTAssertEqual(DisplayInputSource.fromVCPValue(0x001B), .usbC)

        // Pro VCP packet encoding (Factory Reset 0x04, RGB 0x16/0x18/0x1A, Sharpness 0x87, Mute 0x8D, Standby 0xD6)
        let factoryPkt = DisplayDDCAdapter.buildWritePacket(vcp: .factoryReset, value: 1)
        XCTAssertEqual(factoryPkt[2], 0x04)
        XCTAssertEqual(factoryPkt[4], 0x01)
        let mutePkt = DisplayDDCAdapter.buildWritePacket(vcp: .audioMute, value: 0x01)
        XCTAssertEqual(mutePkt[2], 0x8D)
        let standbyPkt = DisplayDDCAdapter.buildWritePacket(vcp: .powerMode, value: 0x04)
        XCTAssertEqual(standbyPkt[2], 0xD6)
        XCTAssertEqual(standbyPkt[4], 0x04)

        // Apple Silicon IORegistry bus key matching between IOMobileFramebufferShim and DCPAVServiceProxy
        XCTAssertEqual(
            DisplayDDCAdapter.extractDisplayBusKey(
                fromRegistryPath: "IOService:/AppleARMPE/arm-io@10F00000/AppleH16GFamilyIO/dispext2@4000000/IOMobileFramebufferShim"
            ),
            "ext2"
        )
        XCTAssertEqual(
            DisplayDDCAdapter.extractDisplayBusKey(
                fromRegistryPath: "IOService:/AppleARMPE/arm-io@10F00000/AppleH16GFamilyIO/dcpext2@6E00000/AppleASCWrapV6/dispext2:dcpav-service-epic:0/DCPAVServiceProxy"
            ),
            "ext2"
        )
        XCTAssertEqual(
            DisplayDDCAdapter.extractDisplayBusKey(
                fromRegistryPath: "IOService:/AppleARMPE/arm-io@10F00000/AppleH16GFamilyIO/dcpext0@A2E00000/dispext0:dcpav-service-epic:0/DCPAVServiceProxy"
            ),
            "ext0"
        )
    }

    func testDisplayMainOriginMathColorSyncAndLiveHardwareProbe() throws {
        let top = DisplayTopologyNode(
            id: 3, name: "DELL U4025QW", originX: 0, originY: 0, width: 3840, height: 1620,
            pixelWidth: 7680, pixelHeight: 3240, isHiDPI: true, isBuiltIn: false, isMain: true,
            refreshRate: 120, brightness: 0.9, contrast: 75, speakerVolume: 0,
            supportsDDC: true, controlMethod: .ddcHardware, activeInput: .usbCAlt
        )
        let bottom = DisplayTopologyNode(
            id: 4, name: "ASM-156UCT", originX: 960, originY: 1620, width: 1920, height: 1080,
            pixelWidth: 3840, pixelHeight: 2160, isHiDPI: true, isBuiltIn: false, isMain: false,
            refreshRate: 60, brightness: 0.9, contrast: 50, speakerVolume: 50,
            supportsDDC: true, controlMethod: .ddcHardware, activeInput: nil
        )
        let shifted = DisplayBroker.computeMainDisplayOrigins(for: [top, bottom], newMainID: 4)
        XCTAssertEqual(shifted[4], CGPoint(x: 0, y: 0))
        XCTAssertEqual(shifted[3], CGPoint(x: -960, y: -1620))

        let ddc = DisplayDDCAdapter()
        let broker = DisplayBroker(ddc: ddc)
        let iccProfiles = broker.listColorProfiles()
        XCTAssertFalse(iccProfiles.isEmpty)
        XCTAssertTrue(iccProfiles.contains { $0.name.contains("Display P3") || $0.name.contains("sRGB") })

        // Protection lock toggle
        let mainID = CGMainDisplayID()
        broker.setProtectionLock(true, for: mainID)
        XCTAssertTrue(broker.isProtectionLocked(for: mainID))
        broker.setProtectionLock(false, for: mainID)
        XCTAssertFalse(broker.isProtectionLocked(for: mainID))

        // Live hardware bus match & VCP probe verification on connected external monitors (non-mutating read-only)
        ddc.refreshAVServices()
        let activeNodes = broker.topologySnapshot().filter { !$0.isBuiltIn && $0.supportsDDC }
        for node in activeNodes {
            let snap = ddc.probeHardwareState(for: node.id, includeFineTuning: true)
            if snap == nil, ddc.isBusUnresponsive(for: node.id) {
                // 코드 결함이 아니라 연결된 모니터가 DDC에 응답하지 않는 상태. 이 판정 자체는 DDCBusSessionTests가 검증한다.
                throw XCTSkip("\(node.name)의 DDC 버스가 응답하지 않아 실기기 읽기를 확인하지 못했습니다.")
            }
            XCTAssertNotNil(snap, "Expected hardware DDC snapshot for \(node.name)")
            if let snap {
                XCTAssertNotNil(snap.brightnessPercent, "Expected hardware brightness read for \(node.name)")
                if let briPct = snap.brightnessPercent {
                    XCTAssertEqual(Int((ddc.brightness(for: node.id) * 100.0).rounded()), briPct)
                }
            }
        }
    }

    func testDisplayBrokerTopologyProfilesMediaKeysAndSafeVirtualFallback() throws {
        let ddc = DisplayDDCAdapter()
        let broker = DisplayBroker(ddc: ddc)

        // Pure coordinate resolution across dual virtual topology nodes
        let leftNode = DisplayTopologyNode(
            id: 101, name: "Built-in", originX: 0, originY: 0, width: 1512, height: 982,
            pixelWidth: 3024, pixelHeight: 1964, isHiDPI: true, isBuiltIn: true, isMain: true,
            refreshRate: 120, brightness: 0.75, contrast: 75, speakerVolume: 50,
            supportsDDC: false, controlMethod: .displayServices, activeInput: nil
        )
        let rightNode = DisplayTopologyNode(
            id: 202, name: "LG 4K", originX: 1512, originY: 0, width: 1920, height: 1080,
            pixelWidth: 3840, pixelHeight: 2160, isHiDPI: true, isBuiltIn: false, isMain: false,
            refreshRate: 60, brightness: 0.60, contrast: 80, speakerVolume: 40,
            supportsDDC: true, controlMethod: .ddcHardware, activeInput: .usbC
        )
        XCTAssertEqual(DisplayBroker.resolveDisplayID(atCGPoint: CGPoint(x: 400, y: 400), in: [leftNode, rightNode]), 101)
        XCTAssertEqual(DisplayBroker.resolveDisplayID(atCGPoint: CGPoint(x: 2000, y: 500), in: [leftNode, rightNode]), 202)
        XCTAssertEqual(DisplayBroker.stepBrightness(current: 0.10, delta: -0.0625), 0.05, accuracy: 0.001)
        XCTAssertEqual(DisplayBroker.stepBrightness(current: 0.98, delta: 0.0625), 1.0, accuracy: 0.001)

        // Profile capture & Codable round-trip
        let profile = broker.captureCurrentProfile(name: "Office Desk")
        let encoded = try JSONEncoder().encode(profile)
        let decoded = try JSONDecoder().decode(DisplayEnvironmentProfile.self, from: encoded)
        XCTAssertEqual(decoded.name, "Office Desk")
        XCTAssertEqual(decoded.topologySignature, profile.topologySignature)

        // GlobalEventTapHub media key routing subscribe & clean unregister
        let testOwner = "modiv.display.test.\(UUID().uuidString.prefix(6))"
        broker.enableMediaKeyRouting(owner: testOwner, syncBrightness: true)
        XCTAssertTrue(broker.isMediaKeyRoutingEnabled)
        XCTAssertTrue(GlobalEventTapHub.shared.registeredOwners().contains(testOwner))
        broker.disableMediaKeyRouting()
        XCTAssertFalse(broker.isMediaKeyRoutingEnabled)
        XCTAssertFalse(GlobalEventTapHub.shared.registeredOwners().contains(testOwner))

        // DDC software fallback for nonexistent display ID safely returns unsupported without crashing
        let invalidWrite = ddc.setBrightness(0.08, for: 0xDEAD_BEEF, allowUltraLow: true)
        XCTAssertFalse(invalidWrite.ok)
        XCTAssertEqual(invalidWrite.method, .unsupported)

        // Virtual display capability check never crashes
        _ = broker.isVirtualDisplaySupported()
    }

    // MARK: - #7 AudioBroker & AudioProcessTapEngine Tests

    func testAudioDevicePriorityResolverAndBluetoothMicGuard() {
        let airpods = AudioDeviceInfo(
            id: 10, name: "AirPods Pro", uid: "bt-airpods",
            isOutput: true, isInput: true, isBluetooth: true, isBuiltIn: false,
            isDefaultOutput: true, isDefaultInput: false
        )
        let usbDAC = AudioDeviceInfo(
            id: 11, name: "Studio USB DAC", uid: "usb-dac",
            isOutput: true, isInput: false, isBluetooth: false, isBuiltIn: false,
            isDefaultOutput: false, isDefaultInput: false
        )
        let usbMic = AudioDeviceInfo(
            id: 12, name: "Shure MV7", uid: "usb-mic",
            isOutput: false, isInput: true, isBluetooth: false, isBuiltIn: false,
            isDefaultOutput: false, isDefaultInput: false
        )
        let builtInMic = AudioDeviceInfo(
            id: 13, name: "MacBook Pro Microphone", uid: "builtin-mic",
            isOutput: false, isInput: true, isBluetooth: false, isBuiltIn: true,
            isDefaultOutput: false, isDefaultInput: true
        )
        let allDevices = [airpods, usbDAC, usbMic, builtInMic]

        let rules = [
            DevicePriorityRule(deviceUID: "usb-dac", deviceName: "Studio USB DAC", isInput: false, priority: 0),
            DevicePriorityRule(deviceUID: "bt-airpods", deviceName: "AirPods Pro", isInput: false, priority: 1),
            DevicePriorityRule(deviceUID: "bt-airpods", deviceName: "AirPods Pro", isInput: true, priority: 0),
            DevicePriorityRule(deviceUID: "usb-mic", deviceName: "Shure MV7", isInput: true, priority: 1),
            DevicePriorityRule(deviceUID: "builtin-mic", deviceName: "MacBook Pro Microphone", isInput: true, priority: 2)
        ]

        // Output priority picks USB DAC first
        let bestOut = AudioBroker.selectPreferredDevice(
            from: allDevices, rules: rules, isInput: false, blockBluetoothInput: true
        )
        XCTAssertEqual(bestOut?.uid, "usb-dac")

        // Input priority with BT Guard ON must skip AirPods mic and select USB mic
        let bestInGuarded = AudioBroker.selectPreferredDevice(
            from: allDevices, rules: rules, isInput: true, blockBluetoothInput: true
        )
        XCTAssertEqual(bestInGuarded?.uid, "usb-mic")

        // With BT Guard OFF, priority #0 AirPods mic is allowed
        let bestInUnguarded = AudioBroker.selectPreferredDevice(
            from: allDevices, rules: rules, isInput: true, blockBluetoothInput: false
        )
        XCTAssertEqual(bestInUnguarded?.uid, "bt-airpods")

        // CoreAudio listener install & clean teardown
        let broker = AudioBroker()
        broker.setBluetoothMicGuard(enabled: true, preferredMicUID: nil)
        XCTAssertTrue(broker.hasActiveListeners)
        broker.removeCoreAudioListeners()
        XCTAssertFalse(broker.hasActiveListeners)
    }

    func testAudioProcessTapEngineEQPresetsBoostClampingAndSafeFallback() throws {
        let engine = AudioProcessTapEngine()

        // 10-band EQ presets and live AVAudioUnitEQ sync
        XCTAssertEqual(EQPreset.centerFrequencies.count, 10)
        engine.applyEQPreset(.bassBoost)
        let bassState = engine.currentEQState()
        XCTAssertEqual(bassState.preset, .bassBoost)
        XCTAssertEqual(bassState.gains.count, 10)
        XCTAssertEqual(engine.referenceEQBandGains(), EQPreset.bassBoost.defaultGains)

        // Manual band adjustment clamps to [-12, +12] dB and switches to .custom
        engine.setEQBand(index: 5, gainDB: 18.0)
        XCTAssertEqual(engine.currentEQState().preset, .custom)
        XCTAssertEqual(engine.currentEQState().gains[5], 12.0, accuracy: 0.001)
        engine.setEQBand(index: 0, gainDB: -25.0)
        XCTAssertEqual(engine.currentEQState().gains[0], -12.0, accuracy: 0.001)

        // Frequency response curve continuity
        let curve = AudioProcessTapEngine.frequencyResponseCurve(gains: engine.currentEQState().gains, sampleCount: 64)
        XCTAssertEqual(curve.count, 64)

        // Per-app volume 0~200% boost clamping & rule Codable round-trip
        engine.setAppVolume(pid: 99991, bundleID: "com.example.player", volume: 2.5)
        XCTAssertEqual(engine.rule(for: "com.example.player").volume, 2.0, accuracy: 0.001)
        engine.setAppVolume(pid: 99991, bundleID: "com.example.player", volume: -0.4)
        XCTAssertEqual(engine.rule(for: "com.example.player").volume, 0.0, accuracy: 0.001)
        engine.setAppMuted(pid: 99991, bundleID: "com.example.player", muted: true)
        engine.setAppOutputDevice(pid: 99991, bundleID: "com.example.player", deviceUID: "usb-dac")

        let exported = engine.exportMixRules()
        let encoded = try JSONEncoder().encode(exported)
        let decoded = try JSONDecoder().decode([AppMixRule].self, from: encoded)
        XCTAssertEqual(decoded.first?.bundleID, "com.example.player")
        XCTAssertEqual(decoded.first?.isMuted, true)
        XCTAssertEqual(decoded.first?.targetOutputDeviceUID, "usb-dac")

        // TCC/invalid PID ProcessTap attempt falls back safely without crashing
        let attached = engine.startTap(for: -1, bundleID: "com.invalid.app")
        XCTAssertFalse(attached)
        XCTAssertNotNil(engine.capability().fallbackReason)

        // Process discovery executes safely
        _ = engine.discoverAudioProcesses()
        engine.stopAllTaps()
    }

    // MARK: - Zero-Residue Vault Isolation Across All 3 Flagships

    func testThreeFlagshipsZeroResidueVaultIsolationAndPurge() throws {
        let tmpVaultRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("modiv-av-vault-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpVaultRoot) }

        let vault = try VaultStorage(rootURL: tmpVaultRoot)
        let ids = [FlagshipCatalog.captureID, FlagshipCatalog.displayID, FlagshipCatalog.audioID]
        for id in ids {
            try vault.setKV(pluginID: id, key: "probe_key", value: "probe_val")
            _ = try vault.writeVaultData(Data("payload".utf8), pluginID: id, bucket: "data", relativePath: "state.json")
            let usage = try vault.usage(for: id)
            XCTAssertGreaterThan(usage.dataBytes, 0)
            XCTAssertEqual(usage.kvRowCount, 1)

            let deletedRows = try vault.purgeKV(for: id)
            XCTAssertEqual(deletedRows, 1)
            let vDir = try vault.vaultDirectory(for: id)
            try FileManager.default.removeItem(at: vDir)

            let post = try vault.usage(for: id)
            XCTAssertEqual(post.totalBytes, 0)
            XCTAssertEqual(post.kvRowCount, 0)
        }
        XCTAssertEqual(vault.countPluginPlistsInUserPreferences(), 0)
    }

    // MARK: - Display Brightness Auto-Restore Decision & Persistence Tests

    func testDisplayBrightnessAutoRestoreDecisionAndMatching() throws {
        // 1. 허용 오차 3% 기준 복원 필요 여부 판정 (보조 모니터 20% 리셋 -> 목표 90% 복원)
        XCTAssertTrue(DisplayRestoreDecisionEngine.needsRestore(observedPercent: 20, targetPercent: 90))
        XCTAssertTrue(DisplayRestoreDecisionEngine.needsRestore(observedPercent: 87, targetPercent: 90))
        XCTAssertFalse(DisplayRestoreDecisionEngine.needsRestore(observedPercent: 89, targetPercent: 90))
        XCTAssertFalse(DisplayRestoreDecisionEngine.needsRestore(observedPercent: 90, targetPercent: 90))
        XCTAssertFalse(DisplayRestoreDecisionEngine.needsRestore(observedPercent: 92, targetPercent: 90))

        // 2. 사용자 수동 조절 직후 쿨다운 억제(4초 내 감시 간섭 차단)
        let now = Date()
        XCTAssertFalse(DisplayRestoreDecisionEngine.shouldSuppressForRecentUserEdit(lastUserEdit: nil, now: now))
        XCTAssertTrue(
            DisplayRestoreDecisionEngine.shouldSuppressForRecentUserEdit(
                lastUserEdit: now.addingTimeInterval(-1.5),
                now: now
            )
        )
        XCTAssertFalse(
            DisplayRestoreDecisionEngine.shouldSuppressForRecentUserEdit(
                lastUserEdit: now.addingTimeInterval(-5.0),
                now: now
            )
        )

        // 3. 재부팅/핫플러그로 CGDirectDisplayID가 바뀌어도 영속 키 또는 이름 폴백으로 정확 매칭
        let keyWithSerial = DisplayRestoreDecisionEngine.persistentKey(
            vendor: 0x0610, model: 0x1560, serial: 12345, name: "ASM-156UCT"
        )
        XCTAssertEqual(keyWithSerial, "v1552-m5472-s12345")

        let keyWithoutSerial = DisplayRestoreDecisionEngine.persistentKey(
            vendor: 0x0610, model: 0x1560, serial: 0, name: "ASM-156UCT"
        )
        XCTAssertEqual(keyWithoutSerial, "v1552-m5472-nASM-156UCT")

        let target = DisplayAutoRestoreTarget(
            displayKey: keyWithoutSerial,
            displayName: "ASM-156UCT",
            enabled: true,
            targetBrightness: 90,
            restorePictureSettings: true,
            targetContrast: 50,
            targetColorPreset: DDCColorPreset.user1.rawValue,
            targetRedGain: 50,
            targetGreenGain: 50,
            targetBlueGain: 62
        )
        let targets = [keyWithoutSerial: target]
        XCTAssertEqual(
            DisplayRestoreDecisionEngine.matchTarget(forKey: keyWithoutSerial, name: "ASM-156UCT", in: targets)?.targetBrightness,
            90
        )
        // 포트/어댑터 변경으로 키가 달라져도 대소문자 무관 이름 폴백 매칭 성공
        XCTAssertEqual(
            DisplayRestoreDecisionEngine.matchTarget(forKey: "v999-m888-s0", name: "asm-156uct", in: targets)?.targetBlueGain,
            62
        )

        // 4. Codable 라운드트립 및 범위 클램핑
        let cfg = DisplayAutoRestoreConfig(
            globalEnabled: true,
            watchdogEnabled: true,
            watchdogIntervalSeconds: 2, // 5초 하한으로 클램핑
            targets: targets
        )
        XCTAssertEqual(cfg.watchdogIntervalSeconds, 5)
        let encoded = try JSONEncoder().encode(cfg)
        let decoded = try JSONDecoder().decode(DisplayAutoRestoreConfig.self, from: encoded)
        XCTAssertEqual(decoded, cfg)
        XCTAssertEqual(decoded.targets[keyWithoutSerial]?.targetBrightness, 90)
        XCTAssertEqual(decoded.targets[keyWithoutSerial]?.targetColorPreset, 11)
    }
}
