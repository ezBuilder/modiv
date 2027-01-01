import AppKit
import CoreGraphics
import Darwin
import Foundation
import IOKit
import IOKit.hid

// MARK: - Pointer & Scroll Models

public enum SideButtonAction: String, Codable, Sendable, CaseIterable, Identifiable {
    case none
    case navigateBack
    case navigateForward
    case missionControl
    case spaceLeft
    case spaceRight
    case appExpose
    case smartZoom

    public var id: String { rawValue }

    public var titleKo: String {
        switch self {
        case .none: return "기본 동작"
        case .navigateBack: return "뒤로 가기 (⌘[)"
        case .navigateForward: return "앞으로 가기 (⌘])"
        case .missionControl: return "Mission Control"
        case .spaceLeft: return "왼쪽 스페이스"
        case .spaceRight: return "오른쪽 스페이스"
        case .appExpose: return "앱 Exposé"
        case .smartZoom: return "스마트 확대/축소"
        }
    }

    public var titleEn: String {
        switch self {
        case .none: return "System Default"
        case .navigateBack: return "Navigate Back (⌘[)"
        case .navigateForward: return "Navigate Forward (⌘])"
        case .missionControl: return "Mission Control"
        case .spaceLeft: return "Previous Space"
        case .spaceRight: return "Next Space"
        case .appExpose: return "App Exposé"
        case .smartZoom: return "Smart Zoom"
        }
    }
}

public struct HIDMouseDevice: Identifiable, Codable, Sendable, Equatable {
    public var id: String { String(format: "%04X:%04X", vendorID, productID) }
    public let vendorID: Int
    public let productID: Int
    public let productName: String
    public let manufacturer: String
    public let isBuiltInTrackpad: Bool

    public init(
        vendorID: Int,
        productID: Int,
        productName: String,
        manufacturer: String,
        isBuiltInTrackpad: Bool = false
    ) {
        self.vendorID = vendorID
        self.productID = productID
        self.productName = productName
        self.manufacturer = manufacturer
        self.isBuiltInTrackpad = isBuiltInTrackpad
    }
}

public struct PointerSettings: Codable, Sendable, Equatable {
    public var reverseExternalMouseWheel: Bool
    public var reverseHorizontalWheel: Bool
    public var smoothScrollEnabled: Bool
    public var smoothStepPx: Double
    public var smoothFriction: Double
    public var smoothSpeedMultiplier: Double
    public var disablePointerAcceleration: Bool
    public var button4Action: SideButtonAction
    public var button5Action: SideButtonAction
    public var middleButtonAction: SideButtonAction
    public var capsLockFastTrack: Bool
    public var dragScrollEnabled: Bool
    public var dragScrollTrigger: DragScrollTrigger
    public var dragScrollSpeed: Double
    public var dragScrollNatural: Bool
    public var clickThroughActions: Set<SideButtonAction>
    public var excludedBundleIDs: [String]
    public var appProfiles: [PointerAppProfile]

    private enum CodingKeys: String, CodingKey {
        case reverseExternalMouseWheel
        case reverseHorizontalWheel
        case smoothScrollEnabled
        case smoothStepPx
        case smoothFriction
        case smoothSpeedMultiplier
        case disablePointerAcceleration
        case button4Action
        case button5Action
        case middleButtonAction
        case capsLockFastTrack
        case dragScrollEnabled
        case dragScrollTrigger
        case dragScrollSpeed
        case dragScrollNatural
        case clickThroughActions
        case excludedBundleIDs
        case appProfiles
    }

    public init(
        reverseExternalMouseWheel: Bool = true,
        reverseHorizontalWheel: Bool = false,
        smoothScrollEnabled: Bool = true,
        smoothStepPx: Double = 36.0,
        smoothFriction: Double = 0.90,
        smoothSpeedMultiplier: Double = 1.15,
        disablePointerAcceleration: Bool = false,
        button4Action: SideButtonAction = .navigateBack,
        button5Action: SideButtonAction = .navigateForward,
        middleButtonAction: SideButtonAction = .missionControl,
        capsLockFastTrack: Bool = false,
        dragScrollEnabled: Bool = false,
        dragScrollTrigger: DragScrollTrigger = .middle,
        dragScrollSpeed: Double = 1.5,
        dragScrollNatural: Bool = false,
        clickThroughActions: Set<SideButtonAction> = [],
        excludedBundleIDs: [String] = [],
        appProfiles: [PointerAppProfile] = []
    ) {
        self.reverseExternalMouseWheel = reverseExternalMouseWheel
        self.reverseHorizontalWheel = reverseHorizontalWheel
        self.smoothScrollEnabled = smoothScrollEnabled
        self.smoothStepPx = smoothStepPx
        self.smoothFriction = smoothFriction
        self.smoothSpeedMultiplier = smoothSpeedMultiplier
        self.disablePointerAcceleration = disablePointerAcceleration
        self.button4Action = button4Action
        self.button5Action = button5Action
        self.middleButtonAction = middleButtonAction
        self.capsLockFastTrack = capsLockFastTrack
        self.dragScrollEnabled = dragScrollEnabled
        self.dragScrollTrigger = dragScrollTrigger
        self.dragScrollSpeed = dragScrollSpeed
        self.dragScrollNatural = dragScrollNatural
        self.clickThroughActions = clickThroughActions
        self.excludedBundleIDs = excludedBundleIDs
        self.appProfiles = appProfiles
    }

    public init(from decoder: Decoder) throws {
        let defaults = PointerSettings()
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.reverseExternalMouseWheel = try container.decodeIfPresent(Bool.self, forKey: .reverseExternalMouseWheel) ?? defaults.reverseExternalMouseWheel
        self.reverseHorizontalWheel = try container.decodeIfPresent(Bool.self, forKey: .reverseHorizontalWheel) ?? defaults.reverseHorizontalWheel
        self.smoothScrollEnabled = try container.decodeIfPresent(Bool.self, forKey: .smoothScrollEnabled) ?? defaults.smoothScrollEnabled
        self.smoothStepPx = try container.decodeIfPresent(Double.self, forKey: .smoothStepPx) ?? defaults.smoothStepPx
        self.smoothFriction = try container.decodeIfPresent(Double.self, forKey: .smoothFriction) ?? defaults.smoothFriction
        self.smoothSpeedMultiplier = try container.decodeIfPresent(Double.self, forKey: .smoothSpeedMultiplier) ?? defaults.smoothSpeedMultiplier
        self.disablePointerAcceleration = try container.decodeIfPresent(Bool.self, forKey: .disablePointerAcceleration) ?? defaults.disablePointerAcceleration
        self.button4Action = try container.decodeIfPresent(SideButtonAction.self, forKey: .button4Action) ?? defaults.button4Action
        self.button5Action = try container.decodeIfPresent(SideButtonAction.self, forKey: .button5Action) ?? defaults.button5Action
        self.middleButtonAction = try container.decodeIfPresent(SideButtonAction.self, forKey: .middleButtonAction) ?? defaults.middleButtonAction
        self.capsLockFastTrack = try container.decodeIfPresent(Bool.self, forKey: .capsLockFastTrack) ?? defaults.capsLockFastTrack
        self.dragScrollEnabled = try container.decodeIfPresent(Bool.self, forKey: .dragScrollEnabled) ?? defaults.dragScrollEnabled
        self.dragScrollTrigger = try container.decodeIfPresent(DragScrollTrigger.self, forKey: .dragScrollTrigger) ?? defaults.dragScrollTrigger
        self.dragScrollSpeed = try container.decodeIfPresent(Double.self, forKey: .dragScrollSpeed) ?? defaults.dragScrollSpeed
        self.dragScrollNatural = try container.decodeIfPresent(Bool.self, forKey: .dragScrollNatural) ?? defaults.dragScrollNatural
        self.clickThroughActions = try container.decodeIfPresent(Set<SideButtonAction>.self, forKey: .clickThroughActions) ?? defaults.clickThroughActions
        self.excludedBundleIDs = try container.decodeIfPresent([String].self, forKey: .excludedBundleIDs) ?? defaults.excludedBundleIDs
        self.appProfiles = try container.decodeIfPresent([PointerAppProfile].self, forKey: .appProfiles) ?? defaults.appProfiles
    }
}

public struct ScrollTransformResult: Sendable, Equatable {
    public let isExternalWheel: Bool
    public let shouldModify: Bool
    public let deltaY: Double
    public let deltaX: Double

    public init(isExternalWheel: Bool, shouldModify: Bool, deltaY: Double, deltaX: Double) {
        self.isExternalWheel = isExternalWheel
        self.shouldModify = shouldModify
        self.deltaY = deltaY
        self.deltaX = deltaX
    }
}

// MARK: - 120Hz Inertia Physics Integrator (Pure & Testable)

public struct InertiaPhysicsState: Sendable, Equatable {
    public var velocityY: Double
    public var velocityX: Double

    public init(velocityY: Double = 0, velocityX: Double = 0) {
        self.velocityY = velocityY
        self.velocityX = velocityX
    }

    public mutating func injectImpulse(
        deltaY: Double,
        deltaX: Double,
        stepPx: Double,
        speedMultiplier: Double
    ) {
        let clampedStep = max(8.0, min(100.0, stepPx))
        let clampedMult = max(0.4, min(3.5, speedMultiplier))
        let impulseScale = clampedStep * clampedMult * 8.5

        // 반대 방향 급전환 시 잔여 관성을 즉시 감쇠해 즉각 반응 보장
        if (velocityY > 0 && deltaY < 0) || (velocityY < 0 && deltaY > 0) {
            velocityY *= 0.15
        }
        if (velocityX > 0 && deltaX < 0) || (velocityX < 0 && deltaX > 0) {
            velocityX *= 0.15
        }

        velocityY += deltaY * impulseScale
        velocityX += deltaX * impulseScale
        velocityY = max(-6500, min(6500, velocityY))
        velocityX = max(-6500, min(6500, velocityX))
    }

    /// 120Hz(dt = 1/120) 물리 관성 스텝 계산.
    public mutating func step(dt: Double, friction: Double) -> (emitY: Double, emitX: Double, isActive: Bool) {
        let clampedFriction = max(0.75, min(0.97, friction))
        let clampedDt = max(0.002, min(0.05, dt))

        let emitY = velocityY * clampedDt
        let emitX = velocityX * clampedDt

        let decay = pow(clampedFriction, clampedDt * 120.0)
        velocityY *= decay
        velocityX *= decay

        let threshold = 18.0
        if abs(velocityY) < threshold { velocityY = 0 }
        if abs(velocityX) < threshold { velocityX = 0 }

        let active = (velocityY != 0 || velocityX != 0)
        return (emitY, emitX, active)
    }

    /// 스튜디오 시각화·테스트용 관성 감쇠 곡선 샘플 생성.
    public static func simulateCurve(
        impulse: Double = 1.0,
        stepPx: Double = 36.0,
        friction: Double = 0.90,
        speedMultiplier: Double = 1.15,
        frames: Int = 48
    ) -> [Double] {
        var state = InertiaPhysicsState()
        state.injectImpulse(deltaY: impulse, deltaX: 0, stepPx: stepPx, speedMultiplier: speedMultiplier)
        var samples: [Double] = []
        samples.reserveCapacity(frames)
        for _ in 0..<frames {
            let res = state.step(dt: 1.0 / 120.0, friction: friction)
            samples.append(res.emitY)
        }
        return samples
    }
}

// MARK: - PointerInertiaEngine

/// 플래그십 #11 외장 마우스 독립 스크롤 반전 · 120Hz 물리 관성 보간 · IOHIDManager 기기 감지 · 측면 버튼 제스처 엔진.
/// - `GlobalEventTapHub` 단일 이벤트 탭 공유 (`owner = "modiv.input"`).
/// - 합성 관성 이벤트에는 매직 유저데이터 태그(`0x4D4F4456`)를 붙여 재귀 후킹을 원천 방지한다.
public final class PointerInertiaEngine: @unchecked Sendable {
    public static let shared = PointerInertiaEngine()
    public static let ownerID = "modiv.input"
    private static let syntheticEventTag: Int64 = 0x4D4F_4456 // "MODV"

    private let lock = NSLock()
    private var settings: PointerSettings
    private var lookupTable: PointerProfileLookupTable
    private var activeFrontmostBundleID: String?
    private var activeEffectiveConfig: EffectivePointerConfig
    private var physics = InertiaPhysicsState()
    private var dragScrollState = DragScrollState()
    private var eventTapToken: GlobalEventTapHub.SubscriptionToken?
    private var workspaceObserver: NSObjectProtocol?
    private var inertiaTimer: DispatchSourceTimer?
    private let inertiaQueue = DispatchQueue(label: "app.ezbuilder.modiv.pointer.inertia", qos: .userInteractive)
    private var interceptedWheelCount: UInt64 = 0

    public var onPersistSettings: (@Sendable (String) -> Void)?
    public var onCapsLockFastSwitch: (@Sendable () -> Void)?

    public init() {
        let initialSettings = PointerSettings()
        let initialLookup = PointerProfileLookupTable(settings: initialSettings)
        self.settings = initialSettings
        self.lookupTable = initialLookup
        self.activeEffectiveConfig = initialLookup.globalConfig
    }

    deinit {
        stop()
    }

    // MARK: - Settings & Vault JSON

    public func currentSettings() -> PointerSettings {
        lock.lock()
        defer { lock.unlock() }
        return settings
    }

    public func updateSettings(_ mutate: (inout PointerSettings) -> Void) {
        lock.lock()
        let prevAccel = settings.disablePointerAcceleration
        mutate(&settings)
        let copy = settings
        let rebuilt = PointerProfileLookupTable(settings: copy)
        lookupTable = rebuilt
        activeEffectiveConfig = rebuilt.resolve(frontmostBundleID: activeFrontmostBundleID)
        let persist = onPersistSettings
        lock.unlock()

        if copy.disablePointerAcceleration != prevAccel {
            _ = applyPointerAcceleration(disabled: copy.disablePointerAcceleration)
        }
        if let data = try? JSONEncoder().encode(copy), let json = String(data: data, encoding: .utf8) {
            persist?(json)
        }
    }

    public func upsertAppProfile(_ profile: PointerAppProfile) {
        let norm = profile.normalizedBundleID
        guard !norm.isEmpty else { return }
        var cleaned = profile
        cleaned.bundleID = profile.bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        cleaned.appName = profile.appName.trimmingCharacters(in: .whitespacesAndNewlines)
        updateSettings { s in
            if let idx = s.appProfiles.firstIndex(where: { $0.id == cleaned.id || $0.normalizedBundleID == norm }) {
                cleaned.id = s.appProfiles[idx].id
                s.appProfiles[idx] = cleaned
            } else {
                s.appProfiles.append(cleaned)
            }
        }
    }

    public func deleteAppProfile(id: UUID) {
        updateSettings { s in
            s.appProfiles.removeAll { $0.id == id }
        }
    }

    public func effectiveConfig(for bundleID: String?) -> EffectivePointerConfig {
        lock.lock()
        let table = lookupTable
        lock.unlock()
        return table.resolve(frontmostBundleID: bundleID)
    }

    public func activeEffectiveConfigSnapshot() -> EffectivePointerConfig {
        lock.lock()
        defer { lock.unlock() }
        return activeEffectiveConfig
    }

    public func currentPhysicsVelocity() -> (velocityY: Double, velocityX: Double) {
        lock.lock()
        defer { lock.unlock() }
        return (physics.velocityY, physics.velocityX)
    }

    /// 테스트에서 이벤트 탭을 열지 않고 현재 활성 실효 설정으로 관성 임펄스를 주입한다.
    public func injectPhysicsImpulseForTesting(deltaY: Double, deltaX: Double) {
        lock.lock()
        let effective = activeEffectiveConfig
        if !effective.isExcluded && effective.smoothScrollEnabled {
            let outY = effective.reverseExternalMouseWheel ? -deltaY : deltaY
            let outX = effective.reverseHorizontalWheel ? -deltaX : deltaX
            physics.injectImpulse(
                deltaY: outY,
                deltaX: outX,
                stepPx: effective.smoothStepPx,
                speedMultiplier: effective.smoothSpeedMultiplier
            )
        }
        lock.unlock()
    }

    /// 전면 앱 전환 시 사전 계산된 실효 설정을 교체하고 잔여 관성 스크롤을 즉시 비워 다음 앱으로 새지 않게 한다.
    public func handleFrontmostAppChanged(bundleID: String?) {
        let normalized: String? = {
            guard let raw = bundleID else { return nil }
            let norm = PointerAppProfile.normalizeBundleID(raw)
            return norm.isEmpty ? nil : norm
        }()

        lock.lock()
        let didChange = activeFrontmostBundleID != normalized
        activeFrontmostBundleID = normalized
        activeEffectiveConfig = lookupTable.resolve(frontmostBundleID: normalized)
        var timerToCancel: DispatchSourceTimer?
        if didChange {
            physics = InertiaPhysicsState()
            dragScrollState.reset()
            timerToCancel = inertiaTimer
            inertiaTimer = nil
        }
        lock.unlock()

        if let timerToCancel {
            timerToCancel.setEventHandler {}
            timerToCancel.cancel()
        }
    }

    public func exportSettingsJSON() -> String {
        lock.lock()
        let copy = settings
        lock.unlock()
        guard let data = try? JSONEncoder().encode(copy),
              let str = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return str
    }

    public func importSettingsJSON(_ json: String) {
        guard let data = json.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(PointerSettings.self, from: data) else {
            return
        }
        lock.lock()
        settings = decoded
        let rebuilt = PointerProfileLookupTable(settings: decoded)
        lookupTable = rebuilt
        activeEffectiveConfig = rebuilt.resolve(frontmostBundleID: activeFrontmostBundleID)
        lock.unlock()
    }

    // MARK: - Pure Scroll Direction Separation Logic (Testable)

    /// `scrollWheelEventIsContinuous == 0` (외장 휠 마우스)만 독립 반전하고 트랙패드(`isContinuous == true`)는 원형 유지한다.
    public func transformScrollDelta(
        isContinuous: Bool,
        deltaY: Double,
        deltaX: Double,
        frontmostBundleID: String? = nil
    ) -> ScrollTransformResult {
        let effective = effectiveConfig(for: frontmostBundleID)
        return PointerScrollEvaluator.transformScrollDelta(
            isContinuous: isContinuous,
            deltaY: deltaY,
            deltaX: deltaX,
            effective: effective
        )
    }

    // MARK: - GlobalEventTapHub Start / Stop

    public func start() {
        lock.lock()
        guard eventTapToken == nil else {
            lock.unlock()
            return
        }
        lock.unlock()

        // 이벤트 탭 콜백 밖에서 현재 전면 앱을 1회 초기화하고, 이후 앱 전환 알림으로만 갱신한다.
        let initialBundle = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        handleFrontmostAppChanged(bundleID: initialBundle)

        let observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: nil
        ) { [weak self] notification in
            let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            self?.handleFrontmostAppChanged(bundleID: app?.bundleIdentifier)
        }

        let mask = GlobalEventTapHub.mask(for: [.scrollWheel, .otherMouseDown, .otherMouseDragged, .otherMouseUp, .flagsChanged])
        let token = GlobalEventTapHub.shared.register(
            owner: Self.ownerID,
            eventsOfInterest: mask,
            priority: 80
        ) { [weak self] type, event in
            guard let self else { return Unmanaged.passUnretained(event) }
            return self.handleEvent(type: type, event: event)
        }

        lock.lock()
        eventTapToken = token
        workspaceObserver = observer
        lock.unlock()
    }

    public func stop() {
        lock.lock()
        let token = eventTapToken
        let observer = workspaceObserver
        eventTapToken = nil
        workspaceObserver = nil
        lock.unlock()
        if let observer {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
        if let token {
            GlobalEventTapHub.shared.unregister(token: token)
        }
        stopInertiaTimer()
    }

    private func handleEvent(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        // 합성 이벤트 재귀 차단
        if event.getIntegerValueField(.eventSourceUserData) == Self.syntheticEventTag {
            return Unmanaged.passUnretained(event)
        }

        switch type {
        case .scrollWheel:
            return handleScrollEvent(event)
        case .otherMouseDown:
            return handleOtherMouseDown(event)
        case .otherMouseDragged:
            return handleOtherMouseDragged(event)
        case .otherMouseUp:
            return handleOtherMouseUp(event)
        case .flagsChanged:
            return handleFlagsChanged(event)
        default:
            return Unmanaged.passUnretained(event)
        }
    }

    private func handleScrollEvent(_ event: CGEvent) -> Unmanaged<CGEvent>? {
        // MX Master 프로 모듈이 활성 상태일 때는 중복 휠 후킹을 방지하기 위해 제어권을 양보한다.
        if MXPointerScrollEngine.shared.isActive {
            return Unmanaged.passUnretained(event)
        }
        let isContinuous = event.getIntegerValueField(.scrollWheelEventIsContinuous) != 0
        guard !isContinuous else {
            return Unmanaged.passUnretained(event)
        }

        // 콜백 안에서는 디스크 읽기·JSON 디코딩·NSWorkspace 조회 없이 사전 계산된 실효 설정만 참조한다.
        lock.lock()
        let effective = activeEffectiveConfig
        lock.unlock()

        let rawY = Double(event.getIntegerValueField(.scrollWheelEventDeltaAxis1))
        let rawX = Double(event.getIntegerValueField(.scrollWheelEventDeltaAxis2))
        let transformed = PointerScrollEvaluator.transformScrollDelta(
            isContinuous: false,
            deltaY: rawY,
            deltaX: rawX,
            effective: effective
        )
        guard transformed.shouldModify else {
            return Unmanaged.passUnretained(event)
        }

        lock.lock()
        interceptedWheelCount += 1
        if effective.smoothScrollEnabled {
            physics.injectImpulse(
                deltaY: transformed.deltaY,
                deltaX: transformed.deltaX,
                stepPx: effective.smoothStepPx,
                speedMultiplier: effective.smoothSpeedMultiplier
            )
            lock.unlock()
            ensureInertiaTimerRunning()
            return nil
        }
        lock.unlock()

        // 비관성 즉시 방향 반전 모드
        event.setIntegerValueField(.scrollWheelEventDeltaAxis1, value: Int64(transformed.deltaY.rounded()))
        event.setIntegerValueField(.scrollWheelEventDeltaAxis2, value: Int64(transformed.deltaX.rounded()))
        let ptY = event.getDoubleValueField(.scrollWheelEventPointDeltaAxis1)
        let ptX = event.getDoubleValueField(.scrollWheelEventPointDeltaAxis2)
        if effective.reverseExternalMouseWheel {
            event.setDoubleValueField(.scrollWheelEventPointDeltaAxis1, value: -ptY)
        }
        if effective.reverseHorizontalWheel {
            event.setDoubleValueField(.scrollWheelEventPointDeltaAxis2, value: -ptX)
        }
        return Unmanaged.passUnretained(event)
    }

    private func handleOtherMouseDown(_ event: CGEvent) -> Unmanaged<CGEvent>? {
        let buttonNum = event.getIntegerValueField(.mouseEventButtonNumber)
        // 이벤트 탭 콜백 블로킹 방지: 락 경합 시 대기하지 않고 원본 이벤트를 즉시 통과시킨다.
        guard lock.try() else {
            return Unmanaged.passUnretained(event)
        }
        let effective = activeEffectiveConfig
        if effective.dragScrollEnabled && !effective.isExcluded && buttonNum == effective.dragScrollTrigger.mouseButtonNumber {
            let loc = event.location
            dragScrollState.begin(buttonNumber: buttonNum, x: Double(loc.x), y: Double(loc.y))
            lock.unlock()
            return nil
        }
        lock.unlock()

        guard let action = effective.action(forMouseButtonNumber: buttonNum),
              action != .none else {
            return Unmanaged.passUnretained(event)
        }

        inertiaQueue.async {
            Self.performSideButtonAction(action)
        }
        return effective.shouldPassThrough(action: action) ? Unmanaged.passUnretained(event) : nil
    }

    private func handleOtherMouseDragged(_ event: CGEvent) -> Unmanaged<CGEvent>? {
        let buttonNum = event.getIntegerValueField(.mouseEventButtonNumber)
        guard lock.try() else {
            return Unmanaged.passUnretained(event)
        }
        let effective = activeEffectiveConfig
        guard dragScrollState.isPressed, dragScrollState.activeButtonNumber == buttonNum else {
            lock.unlock()
            return Unmanaged.passUnretained(event)
        }
        let loc = event.location
        let move = dragScrollState.update(
            buttonNumber: buttonNum,
            x: Double(loc.x),
            y: Double(loc.y),
            speed: effective.dragScrollSpeed,
            natural: effective.dragScrollNatural
        )
        lock.unlock()

        guard move.shouldConsume else {
            return Unmanaged.passUnretained(event)
        }
        let pxX = Int32(move.deltaX.rounded())
        let pxY = Int32(move.deltaY.rounded())
        if pxX != 0 || pxY != 0 {
            inertiaQueue.async {
                Self.postSyntheticScroll(deltaX: pxX, deltaY: pxY)
            }
        }
        return nil
    }

    private func handleOtherMouseUp(_ event: CGEvent) -> Unmanaged<CGEvent>? {
        let buttonNum = event.getIntegerValueField(.mouseEventButtonNumber)
        guard lock.try() else {
            return Unmanaged.passUnretained(event)
        }
        let effective = activeEffectiveConfig
        let end = dragScrollState.end(buttonNumber: buttonNum)
        lock.unlock()

        guard end.shouldConsume else {
            return Unmanaged.passUnretained(event)
        }
        if end.shouldSynthesizeClick {
            if let action = effective.action(forMouseButtonNumber: buttonNum), action != .none {
                inertiaQueue.async {
                    Self.performSideButtonAction(action)
                }
                if effective.shouldPassThrough(action: action) {
                    let loc = event.location
                    inertiaQueue.async {
                        Self.postOtherMouseClick(buttonNumber: buttonNum, at: loc)
                    }
                }
            } else {
                let loc = event.location
                inertiaQueue.async {
                    Self.postOtherMouseClick(buttonNumber: buttonNum, at: loc)
                }
            }
        }
        return nil
    }

    private func handleFlagsChanged(_ event: CGEvent) -> Unmanaged<CGEvent>? {
        lock.lock()
        let fastTrack = settings.capsLockFastTrack
        let cb = onCapsLockFastSwitch
        lock.unlock()
        guard fastTrack else { return Unmanaged.passUnretained(event) }
        let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
        if keyCode == 57 { // Caps Lock
            DispatchQueue.main.async { cb?() }
        }
        return Unmanaged.passUnretained(event)
    }

    // MARK: - 120Hz Inertia Timer (Zero-Idle-CPU)

    private func ensureInertiaTimerRunning() {
        lock.lock()
        if inertiaTimer != nil {
            lock.unlock()
            return
        }
        let timer = DispatchSource.makeTimerSource(queue: inertiaQueue)
        timer.schedule(deadline: .now(), repeating: .microseconds(8_333), leeway: .microseconds(500))
        timer.setEventHandler { [weak self] in
            self?.tickInertiaFrame()
        }
        inertiaTimer = timer
        lock.unlock()
        timer.resume()
    }

    private func stopInertiaTimer() {
        lock.lock()
        let timer = inertiaTimer
        inertiaTimer = nil
        physics = InertiaPhysicsState()
        dragScrollState.reset()
        lock.unlock()
        timer?.setEventHandler {}
        timer?.cancel()
    }

    private func tickInertiaFrame() {
        lock.lock()
        let friction = activeEffectiveConfig.smoothFriction
        let stepResult = physics.step(dt: 1.0 / 120.0, friction: friction)
        lock.unlock()

        let pxY = Int32(stepResult.emitY.rounded())
        let pxX = Int32(stepResult.emitX.rounded())
        if pxY != 0 || pxX != 0 {
            if let ev = CGEvent(
                scrollWheelEvent2Source: nil,
                units: .pixel,
                wheelCount: 2,
                wheel1: pxY,
                wheel2: pxX,
                wheel3: 0
            ) {
                ev.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
                ev.setIntegerValueField(.eventSourceUserData, value: Self.syntheticEventTag)
                ev.post(tap: .cghidEventTap)
            }
        }

        if !stepResult.isActive {
            stopInertiaTimer()
        }
    }

    // MARK: - Side Button Gesture Execution

    public static func performSideButtonAction(_ action: SideButtonAction) {
        switch action {
        case .none:
            return
        case .navigateBack:
            postKeyCombo(keyCode: 33, flags: .maskCommand) // Cmd + [
        case .navigateForward:
            postKeyCombo(keyCode: 30, flags: .maskCommand) // Cmd + ]
        case .missionControl:
            postKeyCombo(keyCode: 126, flags: .maskControl) // Ctrl + Up
        case .spaceLeft:
            postKeyCombo(keyCode: 123, flags: .maskControl) // Ctrl + Left
        case .spaceRight:
            postKeyCombo(keyCode: 124, flags: .maskControl) // Ctrl + Right
        case .appExpose:
            postKeyCombo(keyCode: 125, flags: .maskControl) // Ctrl + Down
        case .smartZoom:
            postKeyCombo(keyCode: 24, flags: .maskCommand) // Cmd + +
        }
    }

    private static func postSyntheticScroll(deltaX: Int32, deltaY: Int32) {
        guard let ev = CGEvent(
            scrollWheelEvent2Source: nil,
            units: .pixel,
            wheelCount: 2,
            wheel1: deltaY,
            wheel2: deltaX,
            wheel3: 0
        ) else {
            return
        }
        ev.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        ev.setIntegerValueField(.eventSourceUserData, value: syntheticEventTag)
        ev.post(tap: .cghidEventTap)
    }

    private static func postOtherMouseClick(buttonNumber: Int64, at location: CGPoint) {
        let button = CGMouseButton(rawValue: UInt32(max(0, buttonNumber))) ?? .center
        guard let down = CGEvent(
            mouseEventSource: nil,
            mouseType: .otherMouseDown,
            mouseCursorPosition: location,
            mouseButton: button
        ),
        let up = CGEvent(
            mouseEventSource: nil,
            mouseType: .otherMouseUp,
            mouseCursorPosition: location,
            mouseButton: button
        ) else {
            return
        }
        down.setIntegerValueField(.eventSourceUserData, value: syntheticEventTag)
        up.setIntegerValueField(.eventSourceUserData, value: syntheticEventTag)
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
    }

    private static func postKeyCombo(keyCode: CGKeyCode, flags: CGEventFlags) {
        guard let down = CGEvent(keyboardEventSource: nil, virtualKey: keyCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: nil, virtualKey: keyCode, keyDown: false) else {
            return
        }
        down.flags = flags
        up.flags = flags
        down.setIntegerValueField(.eventSourceUserData, value: syntheticEventTag)
        up.setIntegerValueField(.eventSourceUserData, value: syntheticEventTag)
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
    }

    // MARK: - IOHIDManager External Mouse Detection & Pointer Acceleration

    public func connectedHIDMice() -> [HIDMouseDevice] {
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let match: [String: Any] = [
            kIOHIDDeviceUsagePageKey as String: kHIDPage_GenericDesktop,
            kIOHIDDeviceUsageKey as String: kHIDUsage_GD_Mouse
        ]
        IOHIDManagerSetDeviceMatching(manager, match as CFDictionary)
        let kr = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        defer { IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone)) }
        guard kr == kIOReturnSuccess, let deviceSet = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> else {
            return []
        }

        var found: [HIDMouseDevice] = []
        var seen = Set<String>()
        for dev in deviceSet {
            let vendor = (IOHIDDeviceGetProperty(dev, kIOHIDVendorIDKey as CFString) as? NSNumber)?.intValue ?? 0
            let product = (IOHIDDeviceGetProperty(dev, kIOHIDProductIDKey as CFString) as? NSNumber)?.intValue ?? 0
            let name = (IOHIDDeviceGetProperty(dev, kIOHIDProductKey as CFString) as? String) ?? "HID Mouse"
            let mfg = (IOHIDDeviceGetProperty(dev, kIOHIDManufacturerKey as CFString) as? String) ?? "Generic"
            let isTrackpad = name.localizedCaseInsensitiveContains("trackpad")
            let entry = HIDMouseDevice(
                vendorID: vendor,
                productID: product,
                productName: name,
                manufacturer: mfg,
                isBuiltInTrackpad: isTrackpad
            )
            if !seen.contains(entry.id) {
                seen.insert(entry.id)
                found.append(entry)
            }
        }
        return found.sorted { !$0.isBuiltInTrackpad && $1.isBuiltInTrackpad }
    }

    /// 외장 마우스 포인터 가속 비활성화(1:1 리니어 이동) 적용(dlopen 안전 격리).
    @discardableResult
    public func applyPointerAcceleration(disabled: Bool) -> Bool {
        typealias OpenFn = @convention(c) () -> io_connect_t
        typealias CloseFn = @convention(c) (io_connect_t) -> Void
        typealias SetAccelFn = @convention(c) (io_connect_t, CFString, Double) -> kern_return_t

        guard let handle = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY),
              let openSym = dlsym(handle, "NXOpenEventStatus"),
              let closeSym = dlsym(handle, "NXCloseEventStatus"),
              let setSym = dlsym(handle, "IOHIDSetAccelerationWithKey") else {
            return false
        }
        let nxOpen = unsafeBitCast(openSym, to: OpenFn.self)
        let nxClose = unsafeBitCast(closeSym, to: CloseFn.self)
        let setAccel = unsafeBitCast(setSym, to: SetAccelFn.self)

        let conn = nxOpen()
        guard conn != 0 else { return false }
        defer { nxClose(conn) }

        // -1.0은 macOS IOKit에서 가속 비활성화(1:1 리니어), 0.6875는 macOS 표준 가속
        let target: Double = disabled ? -1.0 : 0.6875
        let kr = setAccel(conn, "HIDMouseAcceleration" as CFString, target)
        return kr == KERN_SUCCESS
    }

    public func isDragScrollActive() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return dragScrollState.isDragging
    }

    public func statsInterceptedCount() -> UInt64 {
        lock.lock()
        defer { lock.unlock() }
        return interceptedWheelCount
    }

    public func estimatedMemoryBytes() -> UInt64 {
        lock.lock()
        let active = eventTapToken != nil
        lock.unlock()
        return active ? 40_960 : 16_384
    }

    public func teardown() {
        stop()
        GlobalEventTapHub.shared.unregister(owner: Self.ownerID)
        DemandDrivenScheduler.shared.unregister(owner: Self.ownerID)
    }
}
