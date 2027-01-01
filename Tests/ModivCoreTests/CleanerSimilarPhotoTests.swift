import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import ModivBrokers
@testable import ModivCore

@Suite("Cleaner Round 51: Perceptual-Hash Similar Photo Finder")
struct CleanerSimilarPhotoTests {

    private func makeTempSandbox() throws -> (root: URL, home: URL) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("modiv-similar-photos-\(UUID().uuidString)")
        let home = root.appendingPathComponent("Home")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        return (root, home)
    }

    private func makeGradientPatternImage(width: Int, height: Int, variant: Int) throws -> CGImage {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        var buffer = [UInt8](repeating: 0, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let idx = (y * width + x) * 4
                let nx = Double(x) / Double(max(1, width - 1))
                let ny = Double(y) / Double(max(1, height - 1))
                if variant == 0 {
                    // Smooth diagonal luminance gradient with a bright upper-left block.
                    let luma = (nx * 0.65 + (1.0 - ny) * 0.35)
                    let block = (x < width / 3 && y < height / 3) ? 0.25 : 0.0
                    let v = UInt8(min(255.0, max(0.0, (luma + block) * 220.0)))
                    buffer[idx] = v
                    buffer[idx + 1] = UInt8(min(255, Int(v) + 12))
                    buffer[idx + 2] = UInt8(max(0, Int(v) - 18))
                    buffer[idx + 3] = 255
                } else {
                    // Visually distinct high-contrast inverse checkerboard / opposing slope.
                    let checker = ((x / max(1, width / 8)) + (y / max(1, height / 8))) % 2 == 0
                    let base = checker ? 235.0 : 20.0
                    let inv = (1.0 - nx) * 30.0
                    let v = UInt8(min(255.0, max(0.0, base + (checker ? -inv : inv))))
                    buffer[idx] = v
                    buffer[idx + 1] = v
                    buffer[idx + 2] = v
                    buffer[idx + 3] = 255
                }
            }
        }
        guard let provider = CGDataProvider(data: Data(buffer) as CFData),
              let image = CGImage(
                  width: width,
                  height: height,
                  bitsPerComponent: 8,
                  bitsPerPixel: 32,
                  bytesPerRow: width * 4,
                  space: colorSpace,
                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                  provider: provider,
                  decode: nil,
                  shouldInterpolate: true,
                  intent: .defaultIntent
              ) else {
            throw NSError(domain: "CleanerSimilarPhotoTests", code: 1)
        }
        return image
    }

    private func writeImage(_ image: CGImage, to url: URL, type: UTType, quality: Double? = nil) throws {
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil) else {
            throw NSError(domain: "CleanerSimilarPhotoTests", code: 2)
        }
        var options: [CFString: Any] = [:]
        if let quality {
            options[kCGImageDestinationLossyCompressionQuality] = quality
        }
        CGImageDestinationAddImage(dest, image, options as CFDictionary)
        guard CGImageDestinationFinalize(dest) else {
            throw NSError(domain: "CleanerSimilarPhotoTests", code: 3)
        }
    }

    // 1. Hash & grouping logic: resized & recompressed versions group together; distinct photos do not.
    @Test("dHash groups resized and recompressed versions of the same photo and excludes distinct photos")
    func testDHashAndGroupingResizedRecompressedVsDistinct() throws {
        let sb = try makeTempSandbox()
        defer { try? FileManager.default.removeItem(at: sb.root) }

        let scanDir = sb.root.appendingPathComponent("Photos")
        try FileManager.default.createDirectory(at: scanDir, withIntermediateDirectories: true)

        let originalImg = try makeGradientPatternImage(width: 512, height: 384, variant: 0)
        let resizedImg = try makeGradientPatternImage(width: 256, height: 192, variant: 0)
        let distinctImg = try makeGradientPatternImage(width: 512, height: 384, variant: 1)

        let originalURL = scanDir.appendingPathComponent("sunset_original.png")
        let recompressedURL = scanDir.appendingPathComponent("sunset_resized.jpg")
        let distinctURL = scanDir.appendingPathComponent("checker_distinct.png")

        try writeImage(originalImg, to: originalURL, type: .png)
        try writeImage(resizedImg, to: recompressedURL, type: .jpeg, quality: 0.45)
        try writeImage(distinctImg, to: distinctURL, type: .png)

        let guardObj = CleanerSafetyGuard(
            homeDirectory: sb.home,
            runningAppProvider: StaticRunningAppProvider(apps: [])
        )
        let scanner = CleanerSimilarPhotoScanner(safetyGuard: guardObj)
        let result = scanner.scan(
            rootURL: scanDir,
            maxHammingDistance: CleanerPerceptualHash.defaultMaxHammingDistance
        )

        #expect(!result.wasCancelled)
        #expect(result.scannedPhotos == 3)
        #expect(result.groups.count == 1)

        let group = try #require(result.groups.first)
        #expect(group.items.count == 2)
        // Highest resolution original must be marked first as recommended keep.
        #expect(group.items[0].path == originalURL.path)
        #expect(group.items[1].path == recompressedURL.path)
        #expect(!group.items.contains(where: { $0.path == distinctURL.path }))

        // Keep-at-least-one selection guard protects the recommended keep photo when all are selected.
        let allPaths = Set(group.items.map(\.path))
        let sanitized = CleanerSimilarPhotoSelectionGuard.sanitizeSelection(
            selectedPaths: allPaths,
            groups: result.groups
        )
        #expect(sanitized.allowed.count == 1)
        #expect(sanitized.protectedPaths == Set([originalURL.path]))

        // Cancellation exits cleanly with empty groups.
        let token = CleanerScanCancellation()
        token.cancel()
        let cancelled = scanner.scan(rootURL: scanDir, cancellation: token)
        #expect(cancelled.wasCancelled)
        #expect(cancelled.groups.isEmpty)
    }

    // 2. Protected path exclusion reusing CleanerSafetyGuard.
    @Test("Protected paths and symlink escapes are excluded by CleanerSafetyGuard")
    func testProtectedPathsExcluded() throws {
        let sb = try makeTempSandbox()
        defer { try? FileManager.default.removeItem(at: sb.root) }

        let keychainsDir = sb.home.appendingPathComponent("Library/Keychains")
        let scanDir = sb.home.appendingPathComponent("TestPhotos")
        try FileManager.default.createDirectory(at: keychainsDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: scanDir, withIntermediateDirectories: true)

        let imgA = try makeGradientPatternImage(width: 256, height: 192, variant: 0)
        let imgB = try makeGradientPatternImage(width: 128, height: 96, variant: 0)

        let protectedPhoto = keychainsDir.appendingPathComponent("secret.png")
        let allowedPhoto = scanDir.appendingPathComponent("allowed.png")
        let symlinkToProtected = scanDir.appendingPathComponent("escape.png")

        try writeImage(imgA, to: protectedPhoto, type: .png)
        try writeImage(imgB, to: allowedPhoto, type: .png)
        try FileManager.default.createSymbolicLink(at: symlinkToProtected, withDestinationURL: protectedPhoto)

        let guardObj = CleanerSafetyGuard(
            homeDirectory: sb.home,
            runningAppProvider: StaticRunningAppProvider(apps: [])
        )
        let scanner = CleanerSimilarPhotoScanner(safetyGuard: guardObj)

        // Direct scan of a protected directory returns zero results.
        let directProtected = scanner.scan(rootURL: keychainsDir)
        #expect(directProtected.scannedPhotos == 0)
        #expect(directProtected.groups.isEmpty)

        // Symlink inside an allowed directory pointing to a protected photo is excluded.
        let scanRes = scanner.scan(rootURL: scanDir)
        #expect(scanRes.scannedPhotos == 1)
        #expect(scanRes.groups.isEmpty)
    }
}
