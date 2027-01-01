import AppKit
import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import ScreenCaptureKit
import UniformTypeIdentifiers
import Vision

public struct OCRResult: Sendable, Equatable {
    public let text: String
    public let lines: [String]
    public let barcodes: [String]

    public init(text: String, lines: [String], barcodes: [String]) {
        self.text = text
        self.lines = lines
        self.barcodes = barcodes
    }

    public func toDictionary() -> [String: Any] {
        [
            "text": text,
            "lines": lines,
            "barcodes": barcodes,
            "char_count": text.count
        ]
    }
}

public enum CaptureMode: String, Codable, Sendable, CaseIterable, Identifiable {
    case area
    case window
    case fullScreen
    case timer3s
    case timer5s
    case ocrArea
    case scrollArea

    public var id: String { rawValue }
}

public struct CaptureRecord: Identifiable, Codable, Sendable, Equatable {
    public let id: UUID
    public let createdAt: Date
    public let mode: CaptureMode
    public let width: Int
    public let height: Int
    public let relativePath: String
    public let byteSize: Int
    public var ocrText: String?
    public var barcodes: [String]
    public var isPinned: Bool

    public init(
        id: UUID = UUID(),
        createdAt: Date = Date(),
        mode: CaptureMode,
        width: Int,
        height: Int,
        relativePath: String,
        byteSize: Int,
        ocrText: String? = nil,
        barcodes: [String] = [],
        isPinned: Bool = false
    ) {
        self.id = id
        self.createdAt = createdAt
        self.mode = mode
        self.width = width
        self.height = height
        self.relativePath = relativePath
        self.byteSize = byteSize
        self.ocrText = ocrText
        self.barcodes = barcodes
        self.isPinned = isPinned
    }

    private enum CodingKeys: String, CodingKey {
        case id, createdAt, mode, width, height, relativePath, byteSize, ocrText, barcodes, isPinned
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(UUID.self, forKey: .id)
        self.createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date(timeIntervalSince1970: 0)
        self.mode = try c.decodeIfPresent(CaptureMode.self, forKey: .mode) ?? .area
        self.width = try c.decodeIfPresent(Int.self, forKey: .width) ?? 0
        self.height = try c.decodeIfPresent(Int.self, forKey: .height) ?? 0
        self.relativePath = try c.decode(String.self, forKey: .relativePath)
        self.byteSize = try c.decodeIfPresent(Int.self, forKey: .byteSize) ?? 0
        self.ocrText = try c.decodeIfPresent(String.self, forKey: .ocrText)
        self.barcodes = try c.decodeIfPresent([String].self, forKey: .barcodes) ?? []
        self.isPinned = try c.decodeIfPresent(Bool.self, forKey: .isPinned) ?? false
    }
}

public struct SampledColor: Identifiable, Codable, Sendable, Equatable {
    public let id: UUID
    public let r: Double
    public let g: Double
    public let b: Double
    public let alpha: Double
    public let sampledAt: Date

    public init(
        id: UUID = UUID(),
        r: Double,
        g: Double,
        b: Double,
        alpha: Double = 1.0,
        sampledAt: Date = Date()
    ) {
        self.id = id
        self.r = min(1.0, max(0.0, r))
        self.g = min(1.0, max(0.0, g))
        self.b = min(1.0, max(0.0, b))
        self.alpha = min(1.0, max(0.0, alpha))
        self.sampledAt = sampledAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, r, g, b, alpha, sampledAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(UUID.self, forKey: .id)
        self.r = min(1.0, max(0.0, try c.decode(Double.self, forKey: .r)))
        self.g = min(1.0, max(0.0, try c.decode(Double.self, forKey: .g)))
        self.b = min(1.0, max(0.0, try c.decode(Double.self, forKey: .b)))
        self.alpha = min(1.0, max(0.0, try c.decodeIfPresent(Double.self, forKey: .alpha) ?? 1.0))
        self.sampledAt = try c.decodeIfPresent(Date.self, forKey: .sampledAt) ?? Date(timeIntervalSince1970: 0)
    }

    public var r255: Int { Int((r * 255.0).rounded()) }
    public var g255: Int { Int((g * 255.0).rounded()) }
    public var b255: Int { Int((b * 255.0).rounded()) }

    public var hexString: String {
        String(format: "#%02X%02X%02X", r255, g255, b255)
    }

    public var rgbString: String {
        "rgb(\(r255), \(g255), \(b255))"
    }

    public var swiftUIString: String {
        String(format: "Color(red: %.3f, green: %.3f, blue: %.3f)", r, g, b)
    }

    /// sRGB -> Linear sRGB -> LMS -> OKLab -> OKLCH (Bjorn Ottosson specification).
    public var oklchComponents: (l: Double, c: Double, h: Double) {
        func srgbToLinear(_ u: Double) -> Double {
            u <= 0.04045 ? u / 12.92 : pow((u + 0.055) / 1.055, 2.4)
        }
        let lr = srgbToLinear(r)
        let lg = srgbToLinear(g)
        let lb = srgbToLinear(b)

        let l = 0.4122214708 * lr + 0.5363325363 * lg + 0.0514459929 * lb
        let m = 0.2119034982 * lr + 0.6806995451 * lg + 0.1073969566 * lb
        let s = 0.0883024619 * lr + 0.2817188376 * lg + 0.6299787005 * lb

        let lCube = cbrt(l)
        let mCube = cbrt(m)
        let sCube = cbrt(s)

        let L = 0.2104542553 * lCube + 0.7936177850 * mCube - 0.0040720468 * sCube
        let A = 1.9779984951 * lCube - 2.4285922050 * mCube + 0.4505937099 * sCube
        let B = 0.0259040371 * lCube + 0.7827717662 * mCube - 0.8086757660 * sCube

        let C = hypot(A, B)
        var H = atan2(B, A) * (180.0 / .pi)
        if H < 0 { H += 360.0 }
        if C < 1e-6 { H = 0.0 }
        return (l: max(0.0, min(1.0, L)), c: max(0.0, C), h: H)
    }

    public var oklchString: String {
        let comp = oklchComponents
        return String(format: "oklch(%.3f %.3f %.1f)", comp.l, comp.c, comp.h)
    }

    public static func from(hex: String) -> SampledColor? {
        let cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "#", with: "")
        guard cleaned.count == 6, let val = Int(cleaned, radix: 16) else { return nil }
        return SampledColor(
            r: Double((val >> 16) & 0xFF) / 255.0,
            g: Double((val >> 8) & 0xFF) / 255.0,
            b: Double(val & 0xFF) / 255.0
        )
    }
}

public struct ShareableWindowSummary: Identifiable, Sendable, Equatable {
    public let windowID: CGWindowID
    public let title: String
    public let ownerName: String
    public let bundleID: String?
    public let width: Int
    public let height: Int
    public let isOnScreen: Bool

    public var id: CGWindowID { windowID }

    public init(
        windowID: CGWindowID,
        title: String,
        ownerName: String,
        bundleID: String?,
        width: Int,
        height: Int,
        isOnScreen: Bool
    ) {
        self.windowID = windowID
        self.title = title
        self.ownerName = ownerName
        self.bundleID = bundleID
        self.width = width
        self.height = height
        self.isOnScreen = isOnScreen
    }
}

public struct CaptureOutput: Sendable {
    public let image: CGImage
    public let pngData: Data
    public let width: Int
    public let height: Int
    public let mode: CaptureMode
    public let ocr: OCRResult?

    public init(
        image: CGImage,
        pngData: Data,
        width: Int,
        height: Int,
        mode: CaptureMode,
        ocr: OCRResult? = nil
    ) {
        self.image = image
        self.pngData = pngData
        self.width = width
        self.height = height
        self.mode = mode
        self.ocr = ocr
    }
}

public enum ScrollCaptureError: String, Sendable, Equatable, Error {
    case permissionDenied
    case invalidRegion
    case captureFailed
    case encodeFailed
}

public struct PixelEdgeMeasurement: Sendable, Equatable {
    public let origin: CGPoint
    public let leftDistance: Int
    public let rightDistance: Int
    public let topDistance: Int
    public let bottomDistance: Int

    public var horizontalSpan: Int { leftDistance + rightDistance }
    public var verticalSpan: Int { topDistance + bottomDistance }

    public init(origin: CGPoint, leftDistance: Int, rightDistance: Int, topDistance: Int, bottomDistance: Int) {
        self.origin = origin
        self.leftDistance = leftDistance
        self.rightDistance = rightDistance
        self.topDistance = topDistance
        self.bottomDistance = bottomDistance
    }
}

/// ScreenCaptureKit + screencapture 하이브리드 캡처, 온디바이스 Vision OCR/QR,
/// NSColorSampler 스포이드(HEX/RGB/OKLCH/SwiftUI), CoreImage 블러/모자이크 및 픽셀 자 브로커.
public final class VisionCaptureBroker: @unchecked Sendable {
    public static let shared = VisionCaptureBroker()

    private let ciContext = CIContext(options: [.useSoftwareRenderer: false])
    private let lock = NSLock()
    private let systemToggle: SystemToggleBroker
    private var cachedImageBytes: UInt64 = 0
    private var colorHistory: [SampledColor] = []

    public init(systemToggle: SystemToggleBroker? = nil) {
        self.systemToggle = systemToggle ?? SystemToggleBroker(powerBroker: PowerBroker())
    }

    // MARK: - Vision OCR & QR/Barcode

    /// CGImage 대상 100% 온디바이스 Vision OCR + 바코드/QR 인식.
    public func recognize(cgImage: CGImage) -> OCRResult {
        recognize(cgImage: cgImage, joinLines: false)
    }

    public func recognize(cgImage: CGImage, joinLines: Bool) -> OCRResult {
        var recognizedLines: [String] = []
        var barcodes: [String] = []

        let textRequest = VNRecognizeTextRequest { request, _ in
            guard let observations = request.results as? [VNRecognizedTextObservation] else { return }
            for obs in observations {
                if let top = obs.topCandidates(1).first {
                    recognizedLines.append(top.string)
                }
            }
        }
        textRequest.recognitionLevel = .accurate
        textRequest.recognitionLanguages = ["ko-KR", "en-US"]
        textRequest.usesLanguageCorrection = true

        let barcodeRequest = VNDetectBarcodesRequest { request, _ in
            guard let observations = request.results as? [VNBarcodeObservation] else { return }
            for obs in observations {
                if let payload = obs.payloadStringValue, !payload.isEmpty {
                    barcodes.append(payload)
                }
            }
        }

        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        try? handler.perform([textRequest, barcodeRequest])

        let separator = joinLines ? " " : "\n"
        return OCRResult(
            text: recognizedLines.joined(separator: separator),
            lines: recognizedLines,
            barcodes: barcodes
        )
    }

    public func ocrClipboard(joinLines: Bool = false) -> [String: Any] {
        guard let image = clipboardCGImage() else {
            return ["ok": false, "error": "no_clipboard_image", "text": "", "barcodes": []]
        }
        let result = recognize(cgImage: image, joinLines: joinLines)
        var dict = result.toDictionary()
        dict["ok"] = true
        return dict
    }

    /// screencapture -i -c 로 영역 캡처 후 즉시 온디바이스 OCR 수행.
    public func snapAndOCR(hideDesktop: Bool = false, joinLines: Bool = false) -> [String: Any] {
        let didHide = prepareDesktopHiddenIfNeeded(hideDesktop)
        defer { restoreDesktopHiddenIfNeeded(didHide) }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        proc.arguments = ["-i", "-c"]
        do {
            try proc.run()
            proc.waitUntilExit()
        } catch {
            return ["ok": false, "error": "screencapture_failed"]
        }
        guard proc.terminationStatus == 0 else {
            return ["ok": false, "error": "cancelled"]
        }
        return ocrClipboard(joinLines: joinLines)
    }

    // MARK: - Shareable Windows & ScreenCaptureKit / screencapture Hybrid

    public func listShareableWindows() async -> [ShareableWindowSummary] {
        if PermissionCenter.shared.isGranted(.screenRecording) {
            if let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true) {
                let items = content.windows.compactMap { win -> ShareableWindowSummary? in
                    let frame = win.frame
                    guard frame.width >= 60, frame.height >= 40 else { return nil }
                    let owner = win.owningApplication?.applicationName ?? "App"
                    let bundle = win.owningApplication?.bundleIdentifier
                    if bundle == Bundle.main.bundleIdentifier { return nil }
                    let title = (win.title?.isEmpty == false) ? (win.title ?? owner) : owner
                    return ShareableWindowSummary(
                        windowID: win.windowID,
                        title: title,
                        ownerName: owner,
                        bundleID: bundle,
                        width: Int(frame.width.rounded()),
                        height: Int(frame.height.rounded()),
                        isOnScreen: win.isOnScreen
                    )
                }
                if !items.isEmpty { return Array(items.prefix(24)) }
            }
        }
        return fallbackWindowList()
    }

    private func fallbackWindowList() -> [ShareableWindowSummary] {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            return []
        }
        var result: [ShareableWindowSummary] = []
        for entry in list {
            guard let layer = entry[kCGWindowLayer as String] as? Int, layer == 0,
                  let wid = entry[kCGWindowNumber as String] as? CGWindowID,
                  let boundsDict = entry[kCGWindowBounds as String] as? [String: Any],
                  let rect = CGRect(dictionaryRepresentation: boundsDict as CFDictionary),
                  rect.width >= 60, rect.height >= 40 else { continue }
            let owner = (entry[kCGWindowOwnerName as String] as? String) ?? "Window"
            let rawTitle = (entry[kCGWindowName as String] as? String) ?? ""
            let pid = (entry[kCGWindowOwnerPID as String] as? pid_t) ?? 0
            let bundle = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier
            if bundle == Bundle.main.bundleIdentifier { continue }
            result.append(
                ShareableWindowSummary(
                    windowID: wid,
                    title: rawTitle.isEmpty ? owner : rawTitle,
                    ownerName: owner,
                    bundleID: bundle,
                    width: Int(rect.width.rounded()),
                    height: Int(rect.height.rounded()),
                    isOnScreen: true
                )
            )
            if result.count >= 24 { break }
        }
        return result
    }

    public func captureFullScreen(
        displayID: CGDirectDisplayID? = nil,
        delaySeconds: Int = 0,
        hideDesktop: Bool = false
    ) async -> CaptureOutput? {
        if delaySeconds > 0 {
            try? await Task.sleep(for: .seconds(delaySeconds))
        }
        let didHide = prepareDesktopHiddenIfNeeded(hideDesktop)
        defer { restoreDesktopHiddenIfNeeded(didHide) }

        let targetID = displayID ?? CGMainDisplayID()
        let mode: CaptureMode = delaySeconds == 3 ? .timer3s : (delaySeconds == 5 ? .timer5s : .fullScreen)

        if PermissionCenter.shared.isGranted(.screenRecording),
           let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true),
           let scDisplay = content.displays.first(where: { $0.displayID == targetID }) ?? content.displays.first {
            let filter = SCContentFilter(display: scDisplay, excludingWindows: [])
            let cfg = SCStreamConfiguration()
            let scale = await backingScale(forDisplayID: scDisplay.displayID)
            let px = CaptureDisplayGeometry.pixelDimensions(
                logicalWidth: CGFloat(scDisplay.width),
                logicalHeight: CGFloat(scDisplay.height),
                backingScale: scale
            )
            cfg.width = px.width
            cfg.height = px.height
            cfg.showsCursor = false
            if let cgImg = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg),
               let png = encodePNG(cgImg) {
                copyPNGToClipboard(png)
                trackImageMemory(png.count)
                return CaptureOutput(image: cgImg, pngData: png, width: cgImg.width, height: cgImg.height, mode: mode)
            }
        }

        var args = ["-x", "-t", "png"]
        let activeIDs = await activeDisplayIDs()
        if let displayIndex = CaptureDisplayGeometry.cliDisplayIndex(targetID: targetID, activeDisplayIDs: activeIDs) {
            args.append(contentsOf: ["-D", "\(displayIndex)"])
        }
        return await runScreenCaptureCLIAsync(args: args, mode: mode, runOCR: false)
    }

    public func captureWindow(
        windowID: CGWindowID,
        includeShadow: Bool = true,
        hideDesktop: Bool = false
    ) async -> CaptureOutput? {
        let didHide = prepareDesktopHiddenIfNeeded(hideDesktop)
        defer { restoreDesktopHiddenIfNeeded(didHide) }

        if PermissionCenter.shared.isGranted(.screenRecording),
           let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false),
           let scWin = content.windows.first(where: { $0.windowID == windowID }) {
            let filter = SCContentFilter(desktopIndependentWindow: scWin)
            let cfg = SCStreamConfiguration()
            let scale = await backingScale(forWindowFrame: scWin.frame)
            let px = CaptureDisplayGeometry.pixelDimensions(
                logicalWidth: scWin.frame.width,
                logicalHeight: scWin.frame.height,
                backingScale: scale
            )
            cfg.width = px.width
            cfg.height = px.height
            cfg.ignoreShadowsDisplay = !includeShadow
            cfg.showsCursor = false
            if let cgImg = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg),
               let png = encodePNG(cgImg) {
                copyPNGToClipboard(png)
                trackImageMemory(png.count)
                return CaptureOutput(image: cgImg, pngData: png, width: cgImg.width, height: cgImg.height, mode: .window)
            }
        }

        var args = ["-l", "\(windowID)", "-x", "-t", "png"]
        if !includeShadow { args.insert("-o", at: 0) }
        return await runScreenCaptureCLIAsync(args: args, mode: .window, runOCR: false)
    }

    public func captureInteractive(
        mode: CaptureMode,
        delaySeconds: Int = 0,
        hideDesktop: Bool = false,
        joinOCRLines: Bool = false
    ) async -> CaptureOutput? {
        if delaySeconds > 0 {
            try? await Task.sleep(for: .seconds(delaySeconds))
        }
        let didHide = prepareDesktopHiddenIfNeeded(hideDesktop)
        defer { restoreDesktopHiddenIfNeeded(didHide) }

        let args: [String]
        switch mode {
        case .area, .ocrArea, .scrollArea:
            args = ["-i", "-x", "-t", "png"]
        case .window:
            args = ["-i", "-w", "-x", "-t", "png"]
        case .fullScreen, .timer3s, .timer5s:
            args = ["-x", "-t", "png"]
        }
        return await runScreenCaptureCLIAsync(args: args, mode: mode, runOCR: mode == .ocrArea, joinOCRLines: joinOCRLines)
    }

    /// Captures a single region frame via ScreenCaptureKit using global top-left coordinates
    /// (matching `CGDisplayBounds`) and exact per-display backing scale factor.
    public func captureRegionImage(
        globalTopLeftRect: CGRect,
        excludingWindowIDs: [CGWindowID] = []
    ) async -> Result<CGImage, ScrollCaptureError> {
        guard PermissionCenter.shared.isGranted(.screenRecording) else {
            return .failure(.permissionDenied)
        }
        let targetRect = globalTopLeftRect.standardized
        guard targetRect.width >= 16, targetRect.height >= 16 else {
            return .failure(.invalidRegion)
        }
        guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true) else {
            return .failure(.captureFailed)
        }

        // Choose the display containing the selection center, falling back to largest intersection.
        let center = CGPoint(x: targetRect.midX, y: targetRect.midY)
        let matchedDisplay: SCDisplay? = content.displays.first { display in
            CGDisplayBounds(display.displayID).contains(center)
        } ?? content.displays.max { lhs, rhs in
            let la = targetRect.intersection(CGDisplayBounds(lhs.displayID))
            let ra = targetRect.intersection(CGDisplayBounds(rhs.displayID))
            let lArea = la.isNull ? 0 : la.width * la.height
            let rArea = ra.isNull ? 0 : ra.width * ra.height
            return lArea < rArea
        }

        guard let scDisplay = matchedDisplay else {
            return .failure(.invalidRegion)
        }
        let displayBounds = CGDisplayBounds(scDisplay.displayID)
        guard let sourceRect = CaptureDisplayGeometry.displayLocalSourceRect(
            globalTopLeftRect: targetRect,
            displayBounds: displayBounds
        ) else {
            return .failure(.invalidRegion)
        }

        let excludedSet = Set(excludingWindowIDs)
        let excludedWindows = excludedSet.isEmpty
            ? []
            : content.windows.filter { excludedSet.contains($0.windowID) }

        let filter = SCContentFilter(display: scDisplay, excludingWindows: excludedWindows)
        let cfg = SCStreamConfiguration()
        let scale = await backingScale(forDisplayID: scDisplay.displayID)
        let px = CaptureDisplayGeometry.pixelDimensions(
            logicalWidth: sourceRect.width,
            logicalHeight: sourceRect.height,
            backingScale: scale
        )
        cfg.sourceRect = sourceRect
        cfg.width = px.width
        cfg.height = px.height
        cfg.showsCursor = false

        guard let cgImg = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg) else {
            return .failure(.captureFailed)
        }
        trackImageMemory(cgImg.bytesPerRow * cgImg.height)
        return .success(cgImg)
    }

    /// Returns the primary display height in points (used to convert between AppKit bottom-left
    /// and CoreGraphics / ScreenCaptureKit top-left global coordinate spaces).
    public func primaryDisplayHeight() -> CGFloat {
        CGDisplayBounds(CGMainDisplayID()).height
    }

    @MainActor
    private func backingScale(forDisplayID displayID: CGDirectDisplayID) -> CGFloat {
        for screen in NSScreen.screens {
            if let num = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
               CGDirectDisplayID(num.uint32Value) == displayID {
                return screen.backingScaleFactor
            }
        }
        return NSScreen.main?.backingScaleFactor ?? 2.0
    }

    @MainActor
    private func backingScale(forWindowFrame frame: CGRect) -> CGFloat {
        let center = CGPoint(x: frame.midX, y: frame.midY)
        // SCWindow frames use top-left global coordinates, so compare with CGDisplayBounds, not NSScreen.frame.
        if let id = activeDisplayIDs().first(where: { CGDisplayBounds($0).contains(center) }) {
            return backingScale(forDisplayID: id)
        }
        return NSScreen.main?.backingScaleFactor ?? 2.0
    }

    @MainActor
    private func activeDisplayIDs() -> [CGDirectDisplayID] {
        NSScreen.screens.compactMap { screen in
            guard let num = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
                return nil
            }
            return CGDirectDisplayID(num.uint32Value)
        }
    }

    private func runScreenCaptureCLIAsync(
        args: [String],
        mode: CaptureMode,
        runOCR: Bool,
        joinOCRLines: Bool = false
    ) async -> CaptureOutput? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let result = self?.runScreenCaptureCLI(
                    args: args,
                    mode: mode,
                    runOCR: runOCR,
                    joinOCRLines: joinOCRLines
                )
                continuation.resume(returning: result)
            }
        }
    }

    private func runScreenCaptureCLI(
        args: [String],
        mode: CaptureMode,
        runOCR: Bool,
        joinOCRLines: Bool = false
    ) -> CaptureOutput? {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("modiv-cap-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: tmp) }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        proc.arguments = args + [tmp.path]
        do {
            try proc.run()
            proc.waitUntilExit()
        } catch {
            return nil
        }
        guard proc.terminationStatus == 0,
              let pngData = try? Data(contentsOf: tmp),
              let src = CGImageSourceCreateWithData(pngData as CFData, nil),
              let cgImg = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
            return nil
        }

        var ocr: OCRResult?
        if runOCR {
            let res = recognize(cgImage: cgImg, joinLines: joinOCRLines)
            ocr = res
            if !res.text.isEmpty {
                let pb = NSPasteboard.general
                pb.clearContents()
                pb.setString(res.text, forType: .string)
            }
        } else {
            copyPNGToClipboard(pngData)
        }
        trackImageMemory(pngData.count)
        return CaptureOutput(
            image: cgImg,
            pngData: pngData,
            width: cgImg.width,
            height: cgImg.height,
            mode: mode,
            ocr: ocr
        )
    }

    // MARK: - Non-Destructive Desktop Hide Integration

    private func prepareDesktopHiddenIfNeeded(_ requested: Bool) -> Bool {
        guard requested else { return false }
        if systemToggle.isDesktopHidden() {
            return false
        }
        let res = systemToggle.toggle(key: "hide_desktop", value: true)
        return (res["ok"] as? Bool) == true
    }

    private func restoreDesktopHiddenIfNeeded(_ didHide: Bool) {
        guard didHide else { return }
        _ = systemToggle.toggle(key: "hide_desktop", value: false)
    }

    // MARK: - Color Sampler (NSColorSampler Magnifier Loupe)

    @MainActor
    public func sampleScreenColor(completion: @escaping (SampledColor?) -> Void) {
        let sampler = NSColorSampler()
        sampler.show { [weak self] picked in
            guard let picked, let srgb = picked.usingColorSpace(.sRGB) else {
                completion(nil)
                return
            }
            let sample = SampledColor(
                r: Double(srgb.redComponent),
                g: Double(srgb.greenComponent),
                b: Double(srgb.blueComponent),
                alpha: Double(srgb.alphaComponent)
            )
            self?.recordColor(sample)
            completion(sample)
        }
    }

    public func recordColor(_ color: SampledColor) {
        lock.lock()
        colorHistory.removeAll { $0.hexString == color.hexString }
        colorHistory.insert(color, at: 0)
        if colorHistory.count > 24 {
            colorHistory = Array(colorHistory.prefix(24))
        }
        lock.unlock()
    }

    public func recentColors() -> [SampledColor] {
        lock.lock()
        defer { lock.unlock() }
        return colorHistory
    }

    // MARK: - CoreImage Mosaic / Blur Redaction & Presentation Padding

    /// 지정 사각형(픽셀 좌표, 원점 좌상단) 영역에만 CoreImage 모자이크 또는 가우시안 블러를 합성한다.
    public func renderRedactedImage(
        cgImage: CGImage,
        pixelateRects: [CGRect],
        blurRects: [CGRect],
        pixelScale: CGFloat = 14,
        blurRadius: CGFloat = 12
    ) -> CGImage? {
        guard !pixelateRects.isEmpty || !blurRects.isEmpty else { return cgImage }
        let baseCI = CIImage(cgImage: cgImage)
        let extent = baseCI.extent
        var current = baseCI

        func toCI(_ topLeftRect: CGRect) -> CGRect {
            let y = extent.height - topLeftRect.origin.y - topLeftRect.height
            return CGRect(x: topLeftRect.origin.x, y: y, width: topLeftRect.width, height: topLeftRect.height)
                .intersection(extent)
        }

        if !pixelateRects.isEmpty, let pixFilter = CIFilter(name: "CIPixellate") {
            pixFilter.setValue(baseCI.clampedToExtent(), forKey: kCIInputImageKey)
            pixFilter.setValue(max(4, pixelScale), forKey: kCIInputScaleKey)
            if let pixelated = pixFilter.outputImage?.cropped(to: extent) {
                for rect in pixelateRects {
                    let ciRect = toCI(rect)
                    guard ciRect.width >= 2, ciRect.height >= 2 else { continue }
                    let patch = pixelated.cropped(to: ciRect)
                    current = patch.composited(over: current)
                }
            }
        }

        if !blurRects.isEmpty, let blurFilter = CIFilter(name: "CIGaussianBlur") {
            blurFilter.setValue(baseCI.clampedToExtent(), forKey: kCIInputImageKey)
            blurFilter.setValue(max(2, blurRadius), forKey: kCIInputRadiusKey)
            if let blurred = blurFilter.outputImage?.cropped(to: extent) {
                for rect in blurRects {
                    let ciRect = toCI(rect)
                    guard ciRect.width >= 2, ciRect.height >= 2 else { continue }
                    let patch = blurred.cropped(to: ciRect)
                    current = patch.composited(over: current)
                }
            }
        }

        return ciContext.createCGImage(current, from: extent)
    }

    /// CleanShot X 스타일 프레젠테이션 그라디언트 패딩 + 라운드 코너 + 그림자 합성.
    public func renderPresentationComposite(
        cgImage: CGImage,
        padding: CGFloat,
        cornerRadius: CGFloat,
        startColor: CGColor,
        endColor: CGColor
    ) -> CGImage? {
        let pad = max(0, padding)
        let outW = Int(CGFloat(cgImage.width) + pad * 2)
        let outH = Int(CGFloat(cgImage.height) + pad * 2)
        guard outW > 0, outH > 0 else { return nil }

        let rgb = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: outW,
            height: outH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: rgb,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        if pad > 0, let gradient = CGGradient(colorsSpace: rgb, colors: [startColor, endColor] as CFArray, locations: [0, 1]) {
            ctx.drawLinearGradient(
                gradient,
                start: CGPoint(x: 0, y: CGFloat(outH)),
                end: CGPoint(x: CGFloat(outW), y: 0),
                options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
            )
        }

        let imgRect = CGRect(x: pad, y: pad, width: CGFloat(cgImage.width), height: CGFloat(cgImage.height))
        let radius = min(cornerRadius, min(imgRect.width, imgRect.height) / 2)

        if pad > 0 {
            ctx.saveGState()
            ctx.setShadow(
                offset: CGSize(width: 0, height: -max(4, pad * 0.16)),
                blur: max(12, pad * 0.45),
                color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.34)
            )
            let shadowPath = CGPath(roundedRect: imgRect, cornerWidth: radius, cornerHeight: radius, transform: nil)
            ctx.addPath(shadowPath)
            ctx.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
            ctx.fillPath()
            ctx.restoreGState()
        }

        ctx.saveGState()
        let clipPath = CGPath(roundedRect: imgRect, cornerWidth: radius, cornerHeight: radius, transform: nil)
        ctx.addPath(clipPath)
        ctx.clip()
        ctx.draw(cgImage, in: imgRect)
        ctx.restoreGState()

        return ctx.makeImage()
    }

    // MARK: - Shottr-Style Pixel Distance Ruler (Edge Detection)

    /// 이미지 픽셀 버퍼에서 지정 좌표 상하좌우의 색상 변화 경계(엣지)까지 픽셀 거리를 측정한다.
    public func measurePixelEdges(
        in cgImage: CGImage,
        at point: CGPoint,
        colorThreshold: Int = 22
    ) -> PixelEdgeMeasurement {
        let w = cgImage.width
        let h = cgImage.height
        let px = min(max(0, Int(point.x.rounded())), max(0, w - 1))
        let py = min(max(0, Int(point.y.rounded())), max(0, h - 1))
        guard w > 0, h > 0 else {
            return PixelEdgeMeasurement(origin: point, leftDistance: 0, rightDistance: 0, topDistance: 0, bottomDistance: 0)
        }

        let bytesPerPixel = 4
        let bytesPerRow = w * bytesPerPixel
        var pixels = [UInt8](repeating: 0, count: h * bytesPerRow)
        let rgb = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &pixels,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: rgb,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return PixelEdgeMeasurement(origin: point, leftDistance: 0, rightDistance: 0, topDistance: 0, bottomDistance: 0)
        }
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))

        func pixelAt(_ x: Int, _ y: Int) -> (Int, Int, Int) {
            let idx = y * bytesPerRow + x * bytesPerPixel
            return (Int(pixels[idx]), Int(pixels[idx + 1]), Int(pixels[idx + 2]))
        }

        let seed = pixelAt(px, py)
        func isEdge(_ x: Int, _ y: Int) -> Bool {
            let cur = pixelAt(x, y)
            let diff = abs(cur.0 - seed.0) + abs(cur.1 - seed.1) + abs(cur.2 - seed.2)
            return diff >= colorThreshold * 3
        }

        var left = 0
        var x = px - 1
        while x >= 0 {
            if isEdge(x, py) { break }
            left += 1
            x -= 1
        }

        var right = 0
        x = px + 1
        while x < w {
            if isEdge(x, py) { break }
            right += 1
            x += 1
        }

        var top = 0
        var y = py - 1
        while y >= 0 {
            if isEdge(px, y) { break }
            top += 1
            y -= 1
        }

        var bottom = 0
        y = py + 1
        while y < h {
            if isEdge(px, y) { break }
            bottom += 1
            y += 1
        }

        return PixelEdgeMeasurement(
            origin: CGPoint(x: px, y: py),
            leftDistance: left,
            rightDistance: right,
            topDistance: top,
            bottomDistance: bottom
        )
    }

    // MARK: - Compression & Encoding Helpers

    /// 클립보드 이미지를 ImageIO로 JPEG 압축 후 클립보드에 반영.
    public func compressClipboard(quality: Double = 0.78) -> [String: Any] {
        guard let image = clipboardCGImage() else {
            return ["ok": false, "error": "no_clipboard_image"]
        }
        let pb = NSPasteboard.general
        let originalBytes = (pb.data(forType: .png) ?? pb.data(forType: .tiff))?.count ?? 0

        let outData = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(outData, UTType.jpeg.identifier as CFString, 1, nil) else {
            return ["ok": false, "error": "encoder_unavailable"]
        }
        let clampedQ = min(1.0, max(0.1, quality))
        let options: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: clampedQ]
        CGImageDestinationAddImage(dest, image, options as CFDictionary)
        guard CGImageDestinationFinalize(dest) else {
            return ["ok": false, "error": "encode_failed"]
        }

        let compressed = outData as Data
        pb.clearContents()
        pb.setData(compressed, forType: NSPasteboard.PasteboardType(UTType.jpeg.identifier))

        return [
            "ok": true,
            "original_bytes": originalBytes,
            "compressed_bytes": compressed.count,
            "quality": clampedQ
        ]
    }

    public func encodePNG(_ image: CGImage) -> Data? {
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return out as Data
    }

    /// Downsamples PNG/image data via ImageIO for gallery thumbnails without decoding full 5K buffers.
    public func decodeThumbnail(from data: Data, maxPixelSize: Int) -> CGImage? {
        let safeMax = max(64, maxPixelSize)
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: safeMax
        ]
        return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
    }

    public func copyPNGToClipboard(_ data: Data) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setData(data, forType: .png)
    }

    public func estimatedMemoryBytes() -> UInt64 {
        lock.lock()
        defer { lock.unlock() }
        return cachedImageBytes + UInt64(colorHistory.count * 128)
    }

    public func clearRuntimeCache() {
        lock.lock()
        cachedImageBytes = 0
        lock.unlock()
    }

    private func trackImageMemory(_ bytes: Int) {
        lock.lock()
        cachedImageBytes = min(8 * 1024 * 1024, UInt64(max(0, bytes)))
        lock.unlock()
    }

    public func execute(command: String, arguments: [String: String]) -> [String: Any] {
        switch command {
        case "capture.ocr_clipboard":
            let join = arguments["join_lines"] == "true"
            return ocrClipboard(joinLines: join)
        case "capture.snap_ocr":
            let hide = arguments["hide_desktop"] == "true"
            return snapAndOCR(hideDesktop: hide)
        case "capture.compress_clipboard":
            let q = Double(arguments["quality"] ?? "0.78") ?? 0.78
            return compressClipboard(quality: q)
        case "capture.color_convert":
            guard let hex = arguments["hex"], let col = SampledColor.from(hex: hex) else {
                return ["ok": false, "error": "invalid_hex"]
            }
            return [
                "ok": true,
                "hex": col.hexString,
                "rgb": col.rgbString,
                "oklch": col.oklchString,
                "swiftui": col.swiftUIString
            ]
        default:
            return ["error": "unknown_capture_command", "command": command]
        }
    }

    private func clipboardCGImage() -> CGImage? {
        let pb = NSPasteboard.general
        if let nsImage = NSImage(pasteboard: pb) {
            var rect = NSRect(origin: .zero, size: nsImage.size)
            return nsImage.cgImage(forProposedRect: &rect, context: nil, hints: nil)
        }
        return nil
    }
}
