import AppKit
import ModivBrokers
import SwiftUI

/// 오버레이 패널 슬롯별 고정 Z-레벨 정의.
public enum OverlaySlot: String, CaseIterable, Sendable {
    case windowOverlay  // Window Snap 프리뷰, Alt-Tab 스위처, Loop 레이디얼
    case caretIndicator // 캐럿 인디케이터, 입력 모드 배지
    case menuBarHub     // 메뉴바 허브 (패인/덱) 플로팅 패널
    case notchHub       // 노치 허브 (선반 + 미디어 + Ice Bar + 미니 HUD)
    case actionRing     // Action Ring 원형 컨텍스트 툴 링
    case captureHUD     // 화면 캡처·녹화 도구 바 / 카운트다운
    case meetingAlert   // 미팅 시작 전 전체 화면 / 배너 알림

    var windowLevel: NSWindow.Level {
        switch self {
        case .windowOverlay:  return NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.floatingWindow)) + 1)
        case .caretIndicator: return NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.floatingWindow)) + 2)
        case .menuBarHub:     return NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 1)
        case .notchHub:       return NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 3)
        case .actionRing:     return NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 2)
        case .captureHUD:     return NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 4)
        case .meetingAlert:   return NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.screenSaverWindow)) - 1)
        }
    }
}

/// 7슬롯 고정 Z-레벨 NSPanel 중앙 관리자 (공통 ModivFloatingPanel 기반).
@MainActor
public final class OverlayPanelManager {
    public static let shared = OverlayPanelManager()

    private var panels: [OverlaySlot: ModivFloatingPanel] = [:]
    private var visibleSlots: Set<OverlaySlot> = []

    private init() {}

    /// 현재 화면에 표시 중인 오버레이 슬롯 목록.
    public var activeSlots: Set<OverlaySlot> { visibleSlots }

    /// 특정 슬롯이 표시 중인지 확인.
    public func isVisible(_ slot: OverlaySlot) -> Bool {
        visibleSlots.contains(slot)
    }

    /// 특정 슬롯의 현재 화면 좌표 프레임 반환 (이동·리사이즈 실시간 반영).
    public func currentFrame(for slot: OverlaySlot) -> CGRect? {
        guard visibleSlots.contains(slot), let panel = panels[slot] else { return nil }
        return panel.frame
    }

    /// 특정 슬롯의 프레임을 이동·리사이즈한다 (화면 배율 픽셀 정렬 적용).
    public func updateFrame(for slot: OverlaySlot, frame: CGRect, animate: Bool = false) {
        guard let panel = panels[slot] else { return }
        let targetScreen = NSScreen.modivScreen(containing: CGPoint(x: frame.midX, y: frame.midY))
        let scale = targetScreen?.backingScaleFactor ?? panel.backingScaleFactor
        let aligned = FloatingPanelGeometry.pixelAligned(frame, scale: scale)
        panel.setFrame(aligned, display: true, animate: animate)
    }

    /// 특정 슬롯에 할당된 NSWindow의 windowNumber(CGWindowID) 반환.
    public func windowNumber(for slot: OverlaySlot) -> CGWindowID? {
        guard visibleSlots.contains(slot), let panel = panels[slot], panel.windowNumber > 0 else { return nil }
        return CGWindowID(panel.windowNumber)
    }

    /// 특정 슬롯의 내부 ModivFloatingPanel 접근 (진단·검증 하네스용).
    func panel(for slot: OverlaySlot) -> ModivFloatingPanel? {
        panels[slot]
    }

    /// 특정 슬롯에 SwiftUI 뷰를 표시. 이미 열려 있으면 같은 패널을 재사용해 프레임/콘텐츠만 갱신.
    public func show<Content: View>(
        slot: OverlaySlot,
        frame: CGRect,
        appearance: NSAppearance? = nil,
        activates: Bool = false,
        ignoresMouseEvents: Bool = false,
        policy: FloatingPanelPolicy? = nil,
        onEscape: (() -> Void)? = nil,
        onFrameChanged: ((CGRect) -> Void)? = nil,
        onResignKey: (() -> Void)? = nil,
        @ViewBuilder content: () -> Content
    ) {
        let resolvedPolicy = policy ?? defaultPolicy(
            for: slot,
            frame: frame,
            activates: activates,
            ignoresMouseEvents: ignoresMouseEvents
        )

        let panel = ensurePanel(for: slot, initialFrame: frame, policy: resolvedPolicy)
        panel.appearance = appearance ?? NSApp.effectiveAppearance
        panel.onEscape = onEscape ?? { [weak self] in
            self?.hide(slot: slot)
        }
        panel.onFrameChanged = onFrameChanged
        panel.onResignKey = onResignKey
        panel.applyPolicy(resolvedPolicy)

        let targetScreen = NSScreen.modivScreen(containing: CGPoint(x: frame.midX, y: frame.midY))
        let scale = targetScreen?.backingScaleFactor ?? panel.backingScaleFactor
        let aligned = FloatingPanelGeometry.pixelAligned(frame, scale: scale)
        panel.setFrame(aligned, display: false)

        if resolvedPolicy.isResizable {
            panel.setHostingContent(content())
        } else {
            panel.setHostingContent(
                content()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            )
        }

        panel.present(frame: aligned, level: slot.windowLevel, policy: resolvedPolicy)
        visibleSlots.insert(slot)
    }

    /// 특정 슬롯의 패널을 숨기고 콘텐츠 메모리를 해제한다.
    public func hide(slot: OverlaySlot) {
        guard let panel = panels[slot] else { return }
        panel.onFrameChanged = nil
        panel.onResignKey = nil
        panel.orderOut(nil)
        panel.contentView = nil
        visibleSlots.remove(slot)
    }

    /// 모든 활성 오버레이를 즉시 숨긴다.
    public func hideAll() {
        for slot in OverlaySlot.allCases {
            hide(slot: slot)
        }
    }

    // MARK: - Internal

    private func defaultPolicy(
        for slot: OverlaySlot,
        frame: CGRect,
        activates: Bool,
        ignoresMouseEvents: Bool
    ) -> FloatingPanelPolicy {
        let allowKey = activates
            || slot == .meetingAlert
            || slot == .captureHUD
            || slot == .actionRing
            || slot == .menuBarHub
        return FloatingPanelPolicy(
            isMovable: false,
            isMovableByWindowBackground: false,
            isResizable: false,
            canBecomeKey: allowKey,
            activatesAppOnShow: activates,
            ignoresMouseEvents: ignoresMouseEvents,
            minSize: CGSize(width: max(40, min(frame.width, 120)), height: max(24, min(frame.height, 80))),
            maxSize: CGSize(width: max(frame.width, 1920), height: max(frame.height, 1200))
        )
    }

    private func ensurePanel(
        for slot: OverlaySlot,
        initialFrame: CGRect,
        policy: FloatingPanelPolicy
    ) -> ModivFloatingPanel {
        if let existing = panels[slot] {
            return existing
        }
        let panel = ModivFloatingPanel(
            contentRect: initialFrame,
            level: slot.windowLevel,
            policy: policy,
            title: "Modiv.\(slot.rawValue)"
        )
        panels[slot] = panel
        return panel
    }
}
