import CoreGraphics
import Foundation

/// 플로팅 서피스 종류 (화면별 프레임 영속화 및 정책 프리셋 키).
public enum FloatingSurfaceKind: String, CaseIterable, Codable, Sendable {
    case actionRing = "action_ring"
    case menuBarPane = "menubar_pane"
    case menuBarDeck = "menubar_deck"
    case notchBox = "notch_box"
    case commandPalette = "command_palette"
    case menuBarPopover = "menubar_popover"
}

/// 다중 모니터 좌표·스케일 계산용 순수 화면 디스크립터.
public struct FloatingScreenDescriptor: Equatable, Sendable {
    public let id: String
    public let frame: CGRect
    public let visibleFrame: CGRect
    public let backingScaleFactor: CGFloat

    public init(id: String, frame: CGRect, visibleFrame: CGRect, backingScaleFactor: CGFloat = 2.0) {
        self.id = id
        self.frame = frame
        self.visibleFrame = visibleFrame
        self.backingScaleFactor = max(1.0, backingScaleFactor)
    }
}

/// 플로팅 패널 공통 창 동작 정책 (단위 테스트 검증 가능).
public struct FloatingPanelPolicy: Equatable, Sendable {
    public var isMovable: Bool
    public var isMovableByWindowBackground: Bool
    public var isResizable: Bool
    public var canBecomeKey: Bool
    public var activatesAppOnShow: Bool
    public var ignoresMouseEvents: Bool
    public var minSize: CGSize
    public var maxSize: CGSize

    public init(
        isMovable: Bool,
        isMovableByWindowBackground: Bool,
        isResizable: Bool,
        canBecomeKey: Bool,
        activatesAppOnShow: Bool,
        ignoresMouseEvents: Bool = false,
        minSize: CGSize = CGSize(width: 120, height: 120),
        maxSize: CGSize = CGSize(width: 1440, height: 1080)
    ) {
        self.isMovable = isMovable
        self.isMovableByWindowBackground = isMovableByWindowBackground
        self.isResizable = isResizable
        self.canBecomeKey = canBecomeKey
        self.activatesAppOnShow = activatesAppOnShow
        self.ignoresMouseEvents = ignoresMouseEvents
        self.minSize = minSize
        self.maxSize = maxSize
    }

    public static let actionRing = FloatingPanelPolicy(
        isMovable: true,
        isMovableByWindowBackground: true,
        isResizable: false,
        canBecomeKey: true,
        activatesAppOnShow: false,
        ignoresMouseEvents: false,
        minSize: CGSize(width: 344, height: 344),
        maxSize: CGSize(width: 344, height: 344)
    )

    public static let pane = FloatingPanelPolicy(
        isMovable: true,
        isMovableByWindowBackground: true,
        isResizable: true,
        canBecomeKey: true,
        activatesAppOnShow: true,
        ignoresMouseEvents: false,
        minSize: CGSize(width: 480, height: 480),
        maxSize: CGSize(width: 960, height: 840)
    )

    public static let deck = FloatingPanelPolicy(
        isMovable: true,
        isMovableByWindowBackground: true,
        isResizable: true,
        canBecomeKey: true,
        activatesAppOnShow: true,
        ignoresMouseEvents: false,
        minSize: CGSize(width: 480, height: 400),
        maxSize: CGSize(width: 820, height: 640)
    )

    public static let notchExpanded = FloatingPanelPolicy(
        isMovable: false,
        isMovableByWindowBackground: false,
        isResizable: false,
        canBecomeKey: true,
        activatesAppOnShow: true,
        ignoresMouseEvents: false,
        minSize: CGSize(width: 240, height: 80),
        maxSize: CGSize(width: 720, height: 680)
    )

    public static let notchPassive = FloatingPanelPolicy(
        isMovable: false,
        isMovableByWindowBackground: false,
        isResizable: false,
        canBecomeKey: false,
        activatesAppOnShow: false,
        ignoresMouseEvents: false,
        minSize: CGSize(width: 120, height: 24),
        maxSize: CGSize(width: 560, height: 140)
    )

    public static let commandPalette = FloatingPanelPolicy(
        isMovable: true,
        isMovableByWindowBackground: true,
        isResizable: false,
        canBecomeKey: true,
        activatesAppOnShow: true,
        ignoresMouseEvents: false,
        minSize: CGSize(width: 600, height: 440),
        maxSize: CGSize(width: 600, height: 440)
    )

    public static let menuBarPopover = FloatingPanelPolicy(
        isMovable: false,
        isMovableByWindowBackground: false,
        isResizable: false,
        canBecomeKey: true,
        activatesAppOnShow: true,
        ignoresMouseEvents: false,
        minSize: CGSize(width: 340, height: 420),
        maxSize: CGSize(width: 420, height: 620)
    )
}

/// 화면 경계 보정, 픽셀 정렬, 기본 배치 계산 유틸리티.
public enum FloatingPanelGeometry {
    /// backingScaleFactor 기준 물리 픽셀 경계에 정렬해 1x/2x 흐림을 방지한다.
    public static func pixelAligned(_ rect: CGRect, scale: CGFloat) -> CGRect {
        let s = max(1.0, scale)
        return CGRect(
            x: (rect.origin.x * s).rounded() / s,
            y: (rect.origin.y * s).rounded() / s,
            width: (rect.size.width * s).rounded() / s,
            height: (rect.size.height * s).rounded() / s
        )
    }

    /// 패널 프레임을 대상 화면의 visibleFrame 안으로 안전 보정한다.
    public static func clampFrame(
        _ frame: CGRect,
        to visibleFrame: CGRect,
        margin: CGFloat = 8,
        minSize: CGSize? = nil,
        maxSize: CGSize? = nil,
        scale: CGFloat = 2.0
    ) -> CGRect {
        guard visibleFrame.width > 0, visibleFrame.height > 0 else {
            return pixelAligned(frame, scale: scale)
        }
        let maxAvailW = max(120, visibleFrame.width - margin * 2)
        let maxAvailH = max(120, visibleFrame.height - margin * 2)

        var w = frame.width
        var h = frame.height
        if let minSize {
            w = max(w, min(minSize.width, maxAvailW))
            h = max(h, min(minSize.height, maxAvailH))
        }
        if let maxSize {
            w = min(w, maxSize.width)
            h = min(h, maxSize.height)
        }
        w = min(w, maxAvailW)
        h = min(h, maxAvailH)

        let minX = visibleFrame.minX + margin
        let maxX = max(minX, visibleFrame.maxX - w - margin)
        let minY = visibleFrame.minY + margin
        let maxY = max(minY, visibleFrame.maxY - h - margin)

        let x = min(max(frame.origin.x, minX), maxX)
        let y = min(max(frame.origin.y, minY), maxY)
        return pixelAligned(CGRect(x: x, y: y, width: w, height: h), scale: scale)
    }

    /// 중심점 기준 프레임을 생성하고 visibleFrame 안으로 보정한다.
    public static func clampCentered(
        at center: CGPoint,
        size: CGSize,
        to visibleFrame: CGRect,
        margin: CGFloat = 12,
        scale: CGFloat = 2.0
    ) -> CGRect {
        let raw = CGRect(
            x: center.x - size.width * 0.5,
            y: center.y - size.height * 0.5,
            width: size.width,
            height: size.height
        )
        return clampFrame(raw, to: visibleFrame, margin: margin, scale: scale)
    }

    /// 서피스별 기본 화면 배치 프레임을 계산한다.
    public static func defaultFrame(
        for surface: FloatingSurfaceKind,
        on screen: FloatingScreenDescriptor,
        preferredSize: CGSize,
        margin: CGFloat = 16
    ) -> CGRect {
        let vis = screen.visibleFrame
        let raw: CGRect
        switch surface {
        case .actionRing, .commandPalette:
            raw = CGRect(
                x: vis.midX - preferredSize.width * 0.5,
                y: vis.midY - preferredSize.height * 0.5,
                width: preferredSize.width,
                height: preferredSize.height
            )
        case .menuBarPane, .menuBarDeck:
            raw = CGRect(
                x: vis.midX - preferredSize.width * 0.5,
                y: vis.maxY - preferredSize.height - 24,
                width: preferredSize.width,
                height: preferredSize.height
            )
        case .notchBox:
            raw = CGRect(
                x: screen.frame.midX - preferredSize.width * 0.5,
                y: screen.frame.maxY - preferredSize.height,
                width: preferredSize.width,
                height: preferredSize.height
            )
        case .menuBarPopover:
            raw = CGRect(
                x: vis.maxX - preferredSize.width - 12,
                y: vis.maxY - preferredSize.height - 8,
                width: preferredSize.width,
                height: preferredSize.height
            )
        }
        return clampFrame(raw, to: vis, margin: margin, scale: screen.backingScaleFactor)
    }
}

/// 화면별 플로팅 패널 위치·크기 영속 저장소.
public final class FloatingPanelFrameStore: @unchecked Sendable {
    public static let shared = FloatingPanelFrameStore(defaults: .standard)

    private let defaults: UserDefaults
    private let keyPrefix: String

    public init(defaults: UserDefaults, keyPrefix: String = "modiv.panel.frame.v1") {
        self.defaults = defaults
        self.keyPrefix = keyPrefix
    }

    private func storageKey(surface: FloatingSurfaceKind, screenID: String) -> String {
        "\(keyPrefix).\(surface.rawValue).\(screenID)"
    }

    public func save(frame: CGRect, surface: FloatingSurfaceKind, screenID: String) {
        guard frame.width > 0, frame.height > 0,
              frame.origin.x.isFinite, frame.origin.y.isFinite
        else { return }
        let payload: [Double] = [
            Double(frame.origin.x),
            Double(frame.origin.y),
            Double(frame.size.width),
            Double(frame.size.height)
        ]
        defaults.set(payload, forKey: storageKey(surface: surface, screenID: screenID))
    }

    public func loadRaw(surface: FloatingSurfaceKind, screenID: String) -> CGRect? {
        guard let arr = defaults.array(forKey: storageKey(surface: surface, screenID: screenID)) as? [Double],
              arr.count == 4,
              arr[2] > 0, arr[3] > 0
        else { return nil }
        return CGRect(x: arr[0], y: arr[1], width: arr[2], height: arr[3])
    }

    /// 저장된 프레임을 읽고 현재 화면의 visibleFrame 안으로 안전 보정해 반환한다.
    public func loadClamped(
        surface: FloatingSurfaceKind,
        screen: FloatingScreenDescriptor,
        minSize: CGSize? = nil,
        maxSize: CGSize? = nil,
        margin: CGFloat = 8
    ) -> CGRect? {
        guard let raw = loadRaw(surface: surface, screenID: screen.id) else { return nil }
        return FloatingPanelGeometry.clampFrame(
            raw,
            to: screen.visibleFrame,
            margin: margin,
            minSize: minSize,
            maxSize: maxSize,
            scale: screen.backingScaleFactor
        )
    }

    public func clear(surface: FloatingSurfaceKind, screenID: String) {
        defaults.removeObject(forKey: storageKey(surface: surface, screenID: screenID))
    }
}
