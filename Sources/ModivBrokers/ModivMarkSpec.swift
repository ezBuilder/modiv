import AppKit
import CoreGraphics

/// Modiv 3-조각 기하학 마크의 단일 위치·크기·모서리 사양.
/// SwiftUI `ModivMark`와 AppKit 메뉴바 단색 템플릿 이미지가 같은 배치를 공유한다.
public struct ModivMarkPieceSpec: Sendable, Equatable {
    public enum Role: Sendable, Equatable {
        case topLeft
        case topRight
        case bottom
    }

    public let role: Role
    public let widthRatio: CGFloat
    public let heightRatio: CGFloat
    public let offsetXRatio: CGFloat
    public let offsetYRatio: CGFloat
    public let cornerRatio: CGFloat

    public init(
        role: Role,
        widthRatio: CGFloat,
        heightRatio: CGFloat,
        offsetXRatio: CGFloat,
        offsetYRatio: CGFloat,
        cornerRatio: CGFloat
    ) {
        self.role = role
        self.widthRatio = widthRatio
        self.heightRatio = heightRatio
        self.offsetXRatio = offsetXRatio
        self.offsetYRatio = offsetYRatio
        self.cornerRatio = cornerRatio
    }

    /// 정규화 사양을 지정한 사각형(좌상단 원점 기준) 내 실제 rect와 모서리 반경으로 변환한다.
    public func resolved(in bounds: CGRect) -> ModivMarkResolvedPiece {
        let side = min(bounds.width, bounds.height)
        let w = side * widthRatio
        let h = side * heightRatio
        let cx = bounds.midX + side * offsetXRatio
        let cy = bounds.midY + side * offsetYRatio
        let rect = CGRect(x: cx - w * 0.5, y: cy - h * 0.5, width: w, height: h)
        return ModivMarkResolvedPiece(role: role, rect: rect, cornerRadius: side * cornerRatio)
    }
}

public struct ModivMarkResolvedPiece: Sendable, Equatable {
    public let role: ModivMarkPieceSpec.Role
    public let rect: CGRect
    public let cornerRadius: CGFloat
}

public struct ModivMarkSpec: Sendable, Equatable {
    /// 하단 조각의 가로·세로 비율 (기본 타일 대비).
    public static let bottomWidthScale: CGFloat = 1.08
    public static let bottomHeightScale: CGFloat = 0.94
    /// 타일 크기 대비 모서리 반경 비율 (`0.14 / 0.46`).
    public static let cornerPerTileRatio: CGFloat = 0.14 / 0.46

    public let pieces: [ModivMarkPieceSpec]

    public init(pieces: [ModivMarkPieceSpec]) {
        self.pieces = pieces
    }

    public func pieces(in bounds: CGRect) -> [ModivMarkResolvedPiece] {
        pieces.map { $0.resolved(in: bounds) }
    }

    /// 컬러 `ModivMark`용 겹침 배치 (기존 타이틀바 마크와 픽셀 동일).
    public static let layered: ModivMarkSpec = {
        let tile: CGFloat = 0.46
        let corner: CGFloat = 0.14
        return ModivMarkSpec(pieces: [
            ModivMarkPieceSpec(
                role: .topLeft,
                widthRatio: tile,
                heightRatio: tile,
                offsetXRatio: -0.21,
                offsetYRatio: -0.16,
                cornerRatio: corner
            ),
            ModivMarkPieceSpec(
                role: .topRight,
                widthRatio: tile,
                heightRatio: tile,
                offsetXRatio: 0.21,
                offsetYRatio: -0.16,
                cornerRatio: corner
            ),
            ModivMarkPieceSpec(
                role: .bottom,
                widthRatio: tile * bottomWidthScale,
                heightRatio: tile * bottomHeightScale,
                offsetXRatio: 0,
                offsetYRatio: 0.21,
                cornerRatio: corner
            )
        ])
    }()

    /// 단색 템플릿(메뉴바 18pt)용 분리 배치.
    /// 같은 3-조각 구성과 비율을 유지하면서 1x/2x 모두에서 세 조각이 또렷이 구분되도록 틈을 둔다.
    public static let separated: ModivMarkSpec = {
        let tile: CGFloat = 0.37
        let corner: CGFloat = tile * cornerPerTileRatio
        return ModivMarkSpec(pieces: [
            ModivMarkPieceSpec(
                role: .topLeft,
                widthRatio: tile,
                heightRatio: tile,
                offsetXRatio: -0.235,
                offsetYRatio: -0.22,
                cornerRatio: corner
            ),
            ModivMarkPieceSpec(
                role: .topRight,
                widthRatio: tile,
                heightRatio: tile,
                offsetXRatio: 0.235,
                offsetYRatio: -0.22,
                cornerRatio: corner
            ),
            ModivMarkPieceSpec(
                role: .bottom,
                widthRatio: tile * bottomWidthScale,
                heightRatio: tile * bottomHeightScale,
                offsetXRatio: 0,
                offsetYRatio: 0.23,
                cornerRatio: corner
            )
        ])
    }()
}

public enum ModivMarkRenderer {
    /// 메뉴바 상태 아이콘용 단색 벡터 NSImage (`isTemplate = true`, 기본 18pt).
    /// `hasUpdateDot`가 참이면 우상단에 단색 업데이트 알림 점을 함께 그린다.
    /// `NSImage(size:flipped:drawingHandler:)`를 사용해 1x/2x 디스플레이 모두에서 벡터로 선명하게 그려진다.
    public static func menuBarTemplateImage(
        size: CGFloat = 18,
        hasUpdateDot: Bool = false,
        accessibilityDescription: String = "Modiv 모듈 호스트"
    ) -> NSImage {
        let spec = ModivMarkSpec.separated
        let totalWidth = hasUpdateDot ? size + 5 : size
        let image = NSImage(size: NSSize(width: totalWidth, height: size), flipped: true) { _ in
            NSColor.black.setFill()
            let markRect = CGRect(x: 0, y: 0, width: size, height: size)
            for piece in spec.pieces(in: markRect) {
                let path = NSBezierPath(
                    roundedRect: piece.rect,
                    xRadius: piece.cornerRadius,
                    yRadius: piece.cornerRadius
                )
                path.fill()
            }
            if hasUpdateDot {
                let dotSize = max(3.5, (size * 0.22).rounded())
                let dotRect = CGRect(
                    x: size + 0.5,
                    y: max(1.0, (size * 0.08).rounded()),
                    width: dotSize,
                    height: dotSize
                )
                NSBezierPath(ovalIn: dotRect).fill()
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = accessibilityDescription
        return image
    }
}
