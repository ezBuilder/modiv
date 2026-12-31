import AppKit
import XCTest
@testable import ModivBrokers

final class ModivMarkTests: XCTestCase {
    func testMenuBarTemplateImageProperties() {
        let label = "Modiv 모듈 호스트"
        let image = ModivMarkRenderer.menuBarTemplateImage(size: 18, accessibilityDescription: label)
        XCTAssertTrue(image.isTemplate, "메뉴바 이미지는 템플릿(isTemplate = true)이어야 합니다.")
        XCTAssertEqual(image.size, NSSize(width: 18, height: 18), "메뉴바 이미지는 18pt 정사각형이어야 합니다.")
        XCTAssertEqual(image.accessibilityDescription, label)
    }

    func testSeparatedPiecesDoNotOverlapAt18pt() {
        let canvas = CGRect(x: 0, y: 0, width: 18, height: 18)
        let pieces = ModivMarkSpec.separated.pieces(in: canvas)
        XCTAssertEqual(pieces.count, 3, "Modiv 마크는 정확히 3조각이어야 합니다.")

        for piece in pieces {
            XCTAssertTrue(canvas.contains(piece.rect), "조각 \(piece.role)이 18pt 캔버스를 벗어나면 안 됩니다: \(piece.rect)")
            XCTAssertGreaterThan(piece.cornerRadius, 0)
        }

        for i in 0..<pieces.count {
            for j in (i + 1)..<pieces.count {
                let a = pieces[i].rect
                let b = pieces[j].rect
                XCTAssertFalse(a.intersects(b), "18pt 메뉴바 조각 \(i)와 \(j)는 겹치면 안 됩니다: \(a) vs \(b)")
                let dx = max(0, max(a.minX - b.maxX, b.minX - a.maxX))
                let dy = max(0, max(a.minY - b.maxY, b.minY - a.maxY))
                let gap = hypot(dx, dy)
                XCTAssertGreaterThanOrEqual(gap, 1.2, "18pt 메뉴바 조각 \(i)와 \(j) 사이 틈이 너무 좁습니다: \(gap)pt")
            }
        }
    }

    func testMenuBarTemplateImageRendersThreeSeparateComponentsAt1xAnd2x() {
        let image = ModivMarkRenderer.menuBarTemplateImage(size: 18)
        for scale in [1, 2] {
            let px = 18 * scale
            let components = countOpaqueComponents(in: image, pixelSize: px, scale: CGFloat(scale))
            XCTAssertEqual(
                components,
                3,
                "\(scale)x(\(px)x\(px)px) 렌더 결과에서 세 조각이 서로 떨어져 3개 영역으로 구분되어야 합니다."
            )
        }
    }

    func testLayeredSpecPreservesOriginalModivMarkRatios() {
        let spec = ModivMarkSpec.layered
        XCTAssertEqual(spec.pieces.count, 3)
        XCTAssertEqual(spec.pieces[0].widthRatio, 0.46, accuracy: 1e-9)
        XCTAssertEqual(spec.pieces[0].heightRatio, 0.46, accuracy: 1e-9)
        XCTAssertEqual(spec.pieces[0].offsetXRatio, -0.21, accuracy: 1e-9)
        XCTAssertEqual(spec.pieces[0].offsetYRatio, -0.16, accuracy: 1e-9)
        XCTAssertEqual(spec.pieces[0].cornerRatio, 0.14, accuracy: 1e-9)

        XCTAssertEqual(spec.pieces[1].offsetXRatio, 0.21, accuracy: 1e-9)
        XCTAssertEqual(spec.pieces[1].offsetYRatio, -0.16, accuracy: 1e-9)

        XCTAssertEqual(spec.pieces[2].widthRatio, 0.46 * 1.08, accuracy: 1e-9)
        XCTAssertEqual(spec.pieces[2].heightRatio, 0.46 * 0.94, accuracy: 1e-9)
        XCTAssertEqual(spec.pieces[2].offsetXRatio, 0, accuracy: 1e-9)
        XCTAssertEqual(spec.pieces[2].offsetYRatio, 0.21, accuracy: 1e-9)
        XCTAssertEqual(spec.pieces[2].cornerRatio, 0.14, accuracy: 1e-9)
    }

    private func countOpaqueComponents(in image: NSImage, pixelSize: Int, scale: CGFloat) -> Int {
        var pixels = [UInt8](repeating: 0, count: pixelSize * pixelSize * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &pixels,
            width: pixelSize,
            height: pixelSize,
            bitsPerComponent: 8,
            bytesPerRow: pixelSize * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return 0
        }

        ctx.scaleBy(x: scale, y: scale)
        let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = nsCtx
        image.draw(in: NSRect(x: 0, y: 0, width: 18, height: 18))
        NSGraphicsContext.restoreGraphicsState()

        var visited = [Bool](repeating: false, count: pixelSize * pixelSize)
        var components = 0
        let dirs = [(1, 0), (-1, 0), (0, 1), (0, -1)]

        for y in 0..<pixelSize {
            for x in 0..<pixelSize {
                let idx = y * pixelSize + x
                if visited[idx] || pixels[idx * 4 + 3] < 128 { continue }
                components += 1
                var queue = [(x, y)]
                visited[idx] = true
                var head = 0
                while head < queue.count {
                    let (cx, cy) = queue[head]
                    head += 1
                    for (dx, dy) in dirs {
                        let nx = cx + dx
                        let ny = cy + dy
                        if nx >= 0, nx < pixelSize, ny >= 0, ny < pixelSize {
                            let nIdx = ny * pixelSize + nx
                            if !visited[nIdx], pixels[nIdx * 4 + 3] >= 128 {
                                visited[nIdx] = true
                                queue.append((nx, ny))
                            }
                        }
                    }
                }
            }
        }
        return components
    }
}
