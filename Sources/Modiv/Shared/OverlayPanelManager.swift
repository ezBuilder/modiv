import AppKit
import SwiftUI

/// 모든 플로팅 오버레이의 고정 Z-레벨 슬롯 계약.
public enum OverlaySlot: String, CaseIterable, Sendable {
    /// #5 노치 허브·파일 선반·볼륨/밝기/에어팟 초슬림 HUD
    case notchHub
    /// #4 영역 선택·픽셀 자·색상 루페·화면 핀 고정
    case captureHUD
    /// #9 AltTab 라이브 스위처·Loop 래디얼 메뉴·스냅 고스트 프레임
    case windowOverlay
    /// #10 풀스크린/중앙 미팅 1분 전 알림 (Esc 즉시 닫기)
    case meetingAlert
    /// #11 0.8초 커서 추종 한/영 배지 (클릭 관통)
    case caretIndicator
    /// 포인터 추종 방사형 액션 링 (파일 드래그+⌥ / ⌃⌥R)
    case actionRing
    /// 독립 플로팅 Pane / Deck 공간 허브 (⌃⌥P / ⌃⌥L / 상태바 진입)
    case menuBarHub
}

/// 5슬롯 고정 Z-레벨 NSPanel 중앙 관리자.
/// - hide(slot:) 호출 시 즉시 `orderOut(nil)` + `contentView = nil`로 백킹 스토어 메모리를 0 MB로 해제한다.
@MainActor
public final class OverlayPanelManager {
    public static let shared = OverlayPanelManager()

    private final class OverlayPanel: NSPanel {
        var allowKey: Bool = false
        var onEscape: (() -> Void)?

        override var canBecomeKey: Bool { allowKey }
        override var canBecomeMain: Bool { false }
        override func cancelOperation(_ sender: Any?) { onEscape?() }
    }

    private var panels: [OverlaySlot: OverlayPanel] = [:]

    public init() {}

    public static func windowLevel(for slot: OverlaySlot) -> NSWindow.Level {
        switch slot {
        case .notchHub:
            return NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        case .captureHUD:
            return .screenSaver
        case .windowOverlay:
            return .popUpMenu
        case .meetingAlert:
            return .screenSaver
        case .caretIndicator:
            return .popUpMenu
        case .actionRing:
            return NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 2)
        case .menuBarHub:
            return NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        }
    }

    public static func defaultIgnoresMouseEvents(for slot: OverlaySlot) -> Bool {
        slot == .caretIndicator
    }

    public func show<Content: View>(
        slot: OverlaySlot,
        frame: CGRect,
        appearance: NSAppearance? = nil,
        activates: Bool = false,
        ignoresMouseEvents: Bool? = nil,
        onEscape: (() -> Void)? = nil,
        @ViewBuilder content: () -> Content
    ) {
        let panel = ensurePanel(for: slot, frame: frame)
        panel.level = Self.windowLevel(for: slot)
        panel.ignoresMouseEvents = ignoresMouseEvents ?? Self.defaultIgnoresMouseEvents(for: slot)
        panel.allowKey = activates || slot == .meetingAlert || slot == .windowOverlay || slot == .actionRing || slot == .menuBarHub
        panel.appearance = appearance
        panel.onEscape = onEscape ?? { [weak self] in
            self?.hide(slot: slot)
        }
        panel.setFrame(frame, display: true)

        let hosting = NSHostingView(
            rootView: content()
                .frame(width: frame.width, height: frame.height)
        )
        hosting.sizingOptions = []
        hosting.safeAreaRegions = []
        panel.contentView = hosting

        if panel.allowKey && !panel.ignoresMouseEvents {
            panel.makeKeyAndOrderFront(nil)
        } else {
            panel.orderFrontRegardless()
        }
    }

    public func updateFrame(slot: OverlaySlot, frame: CGRect, animate: Bool = false) {
        guard let panel = panels[slot] else { return }
        panel.setFrame(frame, display: true, animate: animate)
    }

    /// 패널을 숨기고 `contentView = nil`로 백킹 스토어를 즉시 해제한다(유휴 RAM/GPU 0 MB 보장).
    public func hide(slot: OverlaySlot) {
        guard let panel = panels[slot] else { return }
        panel.orderOut(nil)
        panel.contentView = nil
        panel.onEscape = nil
    }

    public func hideAll() {
        for slot in OverlaySlot.allCases {
            hide(slot: slot)
        }
    }

    public func isVisible(slot: OverlaySlot) -> Bool {
        panels[slot]?.isVisible == true
    }

    public func windowNumber(for slot: OverlaySlot) -> CGWindowID? {
        guard let num = panels[slot]?.windowNumber, num > 0 else { return nil }
        return CGWindowID(num)
    }

    public func activeSlots() -> [OverlaySlot] {
        OverlaySlot.allCases.filter { isVisible(slot: $0) }
    }

    private func ensurePanel(for slot: OverlaySlot, frame: CGRect) -> OverlayPanel {
        if let existing = panels[slot] {
            return existing
        }
        let p = OverlayPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.title = "Modiv.\(slot.rawValue)"
        p.isReleasedWhenClosed = false
        p.isFloatingPanel = true
        p.isMovable = false
        p.hidesOnDeactivate = false
        p.animationBehavior = .none
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = (slot != .caretIndicator)
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .transient]
        p.level = Self.windowLevel(for: slot)
        panels[slot] = p
        return p
    }
}
