import AppKit
import ModivBrokers
import SwiftUI

extension NSScreen {
    /// 디스플레이의 고유 식별 문자열 (CGDirectDisplayID 기반).
    var modivScreenID: String {
        if let num = deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
            return "display-\(num.uint32Value)"
        }
        return "display-main"
    }

    /// 순수 좌표·스케일 계산용 디스크립터 변환.
    var modivDescriptor: FloatingScreenDescriptor {
        FloatingScreenDescriptor(
            id: modivScreenID,
            frame: frame,
            visibleFrame: visibleFrame,
            backingScaleFactor: backingScaleFactor
        )
    }

    /// 주어진 전역 AppKit 좌표를 포함하는 화면을 찾고, 없으면 main/first 화면을 반환한다.
    static func modivScreen(containing point: CGPoint) -> NSScreen? {
        screens.first(where: { $0.frame.contains(point) }) ?? main ?? screens.first
    }

    /// 현재 마우스 커서가 있는 화면을 우선 반환한다.
    static func modivActiveScreen() -> NSScreen? {
        modivScreen(containing: NSEvent.mouseLocation)
    }
}

/// Ring·Pane·Deck·Notch·Palette·Popover가 공통으로 쓰는 보더리스 플로팅 NSPanel 기반 클래스.
@MainActor
final class ModivFloatingPanel: NSPanel {
    private(set) var policy: FloatingPanelPolicy
    var onFrameChanged: ((CGRect) -> Void)?
    var onResignKey: (() -> Void)?
    var onEscape: (() -> Void)?

    private struct DragSession {
        let startScreenPoint: CGPoint
        let startWindowOrigin: CGPoint
        let explicitHandle: Bool
        var isDraggingWindow: Bool
    }

    private var observers: [NSObjectProtocol] = []
    private var activeDrag: DragSession?
    private let dragThresholdPt: CGFloat = 4.0
    private let resizeBorderInsetPt: CGFloat = 7.0

    init(
        contentRect: CGRect,
        level: NSWindow.Level,
        policy: FloatingPanelPolicy,
        title: String
    ) {
        self.policy = policy
        var mask: NSWindow.StyleMask = [.borderless, .nonactivatingPanel]
        if policy.isResizable {
            mask.insert(.resizable)
        }
        super.init(contentRect: contentRect, styleMask: mask, backing: .buffered, defer: false)

        self.title = title
        self.level = level
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = false
        self.isReleasedWhenClosed = false
        self.hidesOnDeactivate = false
        self.isFloatingPanel = true
        self.becomesKeyOnlyIfNeeded = false
        self.collectionBehavior = [
            .canJoinAllSpaces,
            .fullScreenAuxiliary,
            .ignoresCycle,
            .transient
        ]
        applyPolicy(policy)
        installWindowObservers()
    }

    deinit {
        for token in observers {
            NotificationCenter.default.removeObserver(token)
        }
    }

    override var canBecomeKey: Bool { policy.canBecomeKey }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }

    func applyPolicy(_ newPolicy: FloatingPanelPolicy) {
        policy = newPolicy
        var mask = styleMask
        mask.insert(.borderless)
        mask.insert(.nonactivatingPanel)
        if newPolicy.isResizable {
            mask.insert(.resizable)
        } else {
            mask.remove(.resizable)
        }
        if styleMask != mask {
            styleMask = mask
        }
        isMovable = newPolicy.isMovable
        // Keep AppKit's implicit window-background drag loop disabled so `sendEvent`
        // handles both real HID and synthetic mouse drags uniformly without stalling
        // on non-activating borderless panels. `policy.isMovableByWindowBackground`
        // remains the single source of truth.
        isMovableByWindowBackground = false
        ignoresMouseEvents = newPolicy.ignoresMouseEvents
        minSize = newPolicy.minSize
        maxSize = newPolicy.maxSize
    }

    /// SwiftUI 루트 뷰를 리사이즈·첫클릭·배경드래그 가능한 공통 호스팅 뷰로 부착한다 (고정 frame 래핑 금지).
    func setHostingContent<Content: View>(_ content: Content) {
        let hosting = ModivFloatingHostingView(rootView: content)
        hosting.translatesAutoresizingMaskIntoConstraints = true
        hosting.autoresizingMask = [.width, .height]
        hosting.sizingOptions = []
        hosting.safeAreaRegions = []
        hosting.appearance = appearance
        hosting.frame = CGRect(origin: .zero, size: frame.size)
        contentView = hosting
    }

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown:
            if handleWindowDragMouseDown(event) {
                return
            }
        case .leftMouseDragged:
            if handleWindowDragMouseDragged(event) {
                return
            }
        case .leftMouseUp:
            if handleWindowDragMouseUp(event) {
                return
            }
        default:
            break
        }
        super.sendEvent(event)
    }

    private func isInteractiveNonDragView(_ view: NSView?) -> Bool {
        var current = view
        while let v = current {
            if v === contentView {
                break
            }
            if v is FloatingPanelDragNSView {
                return false
            }
            if v is NSTextView
                || v is NSTextField
                || v is NSSlider
                || v is NSScroller
                || v is NSSegmentedControl {
                return true
            }
            current = v.superview
        }
        return false
    }

    private func isExplicitDragHandle(_ view: NSView?) -> Bool {
        var current = view
        while let v = current {
            if v is FloatingPanelDragNSView {
                return true
            }
            if v === contentView {
                break
            }
            current = v.superview
        }
        return false
    }

    private func handleWindowDragMouseDown(_ event: NSEvent) -> Bool {
        activeDrag = nil
        guard policy.isMovable, policy.isMovableByWindowBackground else {
            return false
        }
        // Keep native edge/corner resize intact for resizable panels.
        if policy.isResizable {
            let inner = contentLayoutRect.insetBy(dx: resizeBorderInsetPt, dy: resizeBorderInsetPt)
            if !inner.contains(event.locationInWindow) {
                return false
            }
        }

        let hitView = contentView?.hitTest(event.locationInWindow)
        let screenPoint = convertPoint(toScreen: event.locationInWindow)

        if isExplicitDragHandle(hitView) {
            activeDrag = DragSession(
                startScreenPoint: screenPoint,
                startWindowOrigin: frame.origin,
                explicitHandle: true,
                isDraggingWindow: true
            )
            return true
        }

        if isInteractiveNonDragView(hitView) {
            return false
        }

        let wasTextResponder = firstResponder is NSTextView
        activeDrag = DragSession(
            startScreenPoint: screenPoint,
            startWindowOrigin: frame.origin,
            explicitHandle: false,
            isDraggingWindow: false
        )
        super.sendEvent(event)
        // If clicking into a SwiftUI TextField newly activated an NSTextView editor,
        // cancel window drag so text cursor/selection works normally.
        if !wasTextResponder, firstResponder is NSTextView {
            activeDrag = nil
        }
        return true
    }

    private func handleWindowDragMouseDragged(_ event: NSEvent) -> Bool {
        guard var session = activeDrag, policy.isMovable else {
            return false
        }

        let currentScreen = convertPoint(toScreen: event.locationInWindow)
        let dx = currentScreen.x - session.startScreenPoint.x
        let dy = currentScreen.y - session.startScreenPoint.y

        if !session.isDraggingWindow {
            if hypot(dx, dy) < dragThresholdPt {
                return false
            }
            session.isDraggingWindow = true
            activeDrag = session
        }

        let targetOrigin = CGPoint(
            x: session.startWindowOrigin.x + dx,
            y: session.startWindowOrigin.y + dy
        )
        let scale = (screen ?? NSScreen.modivScreen(containing: currentScreen))?.backingScaleFactor ?? backingScaleFactor
        let aligned = FloatingPanelGeometry.pixelAligned(
            CGRect(origin: targetOrigin, size: frame.size),
            scale: scale
        )
        setFrameOrigin(aligned.origin)
        return true
    }

    private func handleWindowDragMouseUp(_ event: NSEvent) -> Bool {
        guard let session = activeDrag else {
            return false
        }
        activeDrag = nil
        guard session.isDraggingWindow else {
            return false
        }
        let center = CGPoint(x: frame.midX, y: frame.midY)
        if let activeScreen = NSScreen.modivScreen(containing: center) {
            let clamped = FloatingPanelGeometry.clampFrame(
                frame,
                to: activeScreen.visibleFrame,
                margin: 6,
                scale: activeScreen.backingScaleFactor
            )
            if clamped.origin != frame.origin {
                setFrameOrigin(clamped.origin)
            }
        }
        onFrameChanged?(frame)
        if !session.explicitHandle,
           let cancelUp = NSEvent.mouseEvent(
               with: .leftMouseUp,
               location: CGPoint(x: -10_000, y: -10_000),
               modifierFlags: event.modifierFlags,
               timestamp: event.timestamp,
               windowNumber: windowNumber,
               context: nil,
               eventNumber: event.eventNumber,
               clickCount: 1,
               pressure: 0
           ) {
            super.sendEvent(cancelUp)
        }
        return true
    }

    /// 화면 배율에 맞춘 픽셀 정렬 프레임으로 패널을 표시하고 포커스를 정합화한다.
    func present(
        frame rawFrame: CGRect,
        level: NSWindow.Level? = nil,
        policy newPolicy: FloatingPanelPolicy? = nil
    ) {
        if let newPolicy {
            applyPolicy(newPolicy)
        }
        if let level {
            self.level = level
        }
        let targetScreen = NSScreen.modivScreen(containing: CGPoint(x: rawFrame.midX, y: rawFrame.midY))
        let scale = targetScreen?.backingScaleFactor ?? backingScaleFactor
        let aligned = FloatingPanelGeometry.pixelAligned(rawFrame, scale: scale)
        setFrame(aligned, display: true)
        contentView?.frame = CGRect(origin: .zero, size: aligned.size)

        if policy.activatesAppOnShow {
            NSApp.activate()
        }
        if policy.canBecomeKey {
            makeKeyAndOrderFront(nil)
        } else {
            orderFrontRegardless()
        }
    }

    /// 현재 패널이 속한 화면 디스크립터와 픽셀 정렬된 프레임을 반환한다.
    func currentScreenDescriptor() -> FloatingScreenDescriptor? {
        let center = CGPoint(x: frame.midX, y: frame.midY)
        return (screen ?? NSScreen.modivScreen(containing: center))?.modivDescriptor
    }

    /// 창 이동/리사이즈 중이나 직후에 호출되는 옵저버 등록.
    private func installWindowObservers() {
        let nc = NotificationCenter.default
        let moveToken = nc.addObserver(
            forName: NSWindow.didMoveNotification,
            object: self,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.onFrameChanged?(self.frame)
            }
        }
        let resizeToken = nc.addObserver(
            forName: NSWindow.didResizeNotification,
            object: self,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.onFrameChanged?(self.frame)
            }
        }
        let resignToken = nc.addObserver(
            forName: NSWindow.didResignKeyNotification,
            object: self,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.onResignKey?()
            }
        }
        observers = [moveToken, resizeToken, resignToken]
    }
}

/// 비활성 플로팅 패널에서 첫 클릭 즉시 응답 + 배경 창 이동을 지원하는 공통 NSHostingView 기반.
@MainActor
final class ModivFloatingHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override var mouseDownCanMoveWindow: Bool {
        // Window dragging is handled centrally in `ModivFloatingPanel.sendEvent(_:)`
        // so AppKit's private `_moveWithEvent` loop never steals `leftMouseDragged`.
        false
    }
}

/// 보더리스 플로팅 패널의 헤더/빈 영역에 배치해 네이티브 WindowServer 드래그를 제공하는 공통 핸들.
struct FloatingPanelDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> FloatingPanelDragNSView {
        FloatingPanelDragNSView()
    }

    func updateNSView(_ nsView: FloatingPanelDragNSView, context: Context) {}
}

final class FloatingPanelDragNSView: NSView {
    override var mouseDownCanMoveWindow: Bool { true }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        if let panel = window as? ModivFloatingPanel, panel.policy.isMovable {
            return
        }
        window?.performDrag(with: event)
    }
}
