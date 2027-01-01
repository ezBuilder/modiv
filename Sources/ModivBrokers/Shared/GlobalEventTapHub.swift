import ApplicationServices
import CoreGraphics
import Foundation

/// 12종 플래그십이 단 하나의 CGEventTap을 공유하는 중앙 이벤트 멀티플렉서.
/// - 구독자가 0명일 때는 CGEventTap과 전용 RunLoop 스레드를 생성하지 않아 유휴 RAM/CPU 0을 유지한다.
/// - tapDisabledByTimeout / tapDisabledByUserInput 수신 시 즉시 tapEnable로 자동 복구해 입력 먹통을 원천 차단한다.
public final class GlobalEventTapHub: @unchecked Sendable {
    public static let shared = GlobalEventTapHub()

    /// 이벤트 처리 핸들러.
    /// - Returns: `nil`을 반환하면 이벤트를 소비(swallow)하고 이후 구독자 및 시스템 전파를 중단한다.
    ///            `Unmanaged.passUnretained(event)`를 반환하면 다음 구독자 및 시스템으로 통과시킨다.
    public typealias EventHandler = @Sendable (_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>?

    public struct SubscriptionToken: Hashable, Sendable {
        public let id: UUID
        public let owner: String

        public init(id: UUID = UUID(), owner: String) {
            self.id = id
            self.owner = owner
        }
    }

    private struct Subscription {
        let token: SubscriptionToken
        let mask: CGEventMask
        let priority: Int
        let handler: EventHandler
    }

    private let lock = NSLock()
    private var subscriptions: [Subscription] = []
    private var tapPort: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var tapThread: EventTapThread?
    private var currentMask: CGEventMask = 0
    private var tapEnabled: Bool = false

    public init() {}

    deinit {
        tearDownTapLocked()
    }

    /// 여러 CGEventType을 단일 CGEventMask로 합성하는 편의 헬퍼.
    public static func mask(for types: [CGEventType]) -> CGEventMask {
        types.reduce(CGEventMask(0)) { acc, type in
            acc | (CGEventMask(1) << type.rawValue)
        }
    }

    /// 미디어 키(NX_SYSDEFINED = rawValue 14) 포함 마스크 상수.
    public static let systemDefinedEventMask: CGEventMask = CGEventMask(1) << 14

    /// 이벤트 구독 등록. `priority`가 높을수록 먼저 이벤트를 전달받는다.
    @discardableResult
    public func register(
        owner: String,
        eventsOfInterest: CGEventMask,
        priority: Int = 0,
        handler: @escaping EventHandler
    ) -> SubscriptionToken {
        let token = SubscriptionToken(owner: owner)
        lock.lock()
        subscriptions.append(
            Subscription(
                token: token,
                mask: eventsOfInterest,
                priority: priority,
                handler: handler
            )
        )
        subscriptions.sort { lhs, rhs in
            if lhs.priority != rhs.priority { return lhs.priority > rhs.priority }
            return lhs.token.id.uuidString < rhs.token.id.uuidString
        }
        reconcileTapLocked()
        lock.unlock()
        return token
    }

    /// 개별 토큰 구독 해제.
    public func unregister(token: SubscriptionToken) {
        lock.lock()
        let before = subscriptions.count
        subscriptions.removeAll { $0.token == token }
        if subscriptions.count != before {
            reconcileTapLocked()
        }
        lock.unlock()
    }

    /// 특정 플래그십 모듈(owner)의 모든 이벤트 구독을 일괄 해제한다(일시중지/0-Byte 삭제 시 필수 호출).
    public func unregister(owner: String) {
        lock.lock()
        let before = subscriptions.count
        subscriptions.removeAll { $0.token.owner == owner }
        if subscriptions.count != before {
            reconcileTapLocked()
        }
        lock.unlock()
    }

    /// 손쉬운 사용/입력 모니터링 권한이 뒤늦게 부여된 경우 기존 구독으로 탭을 재기동한다.
    public func restartTapIfNeeded() {
        lock.lock()
        if !subscriptions.isEmpty && !tapEnabled {
            reconcileTapLocked(forceRebuild: true)
        }
        lock.unlock()
    }

    public var subscriberCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return subscriptions.count
    }

    public var isTapActive: Bool {
        lock.lock()
        defer { lock.unlock() }
        return tapEnabled && tapPort != nil
    }

    public var activeEventMask: CGEventMask {
        lock.lock()
        defer { lock.unlock() }
        return subscriptions.reduce(CGEventMask(0)) { $0 | $1.mask }
    }

    public func registeredOwners() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return Array(Set(subscriptions.map { $0.token.owner })).sorted()
    }

    // MARK: - Tap Lifecycle

    private func reconcileTapLocked(forceRebuild: Bool = false) {
        let desiredMask = subscriptions.reduce(CGEventMask(0)) { $0 | $1.mask }
        if subscriptions.isEmpty || desiredMask == 0 {
            tearDownTapLocked()
            return
        }
        if !forceRebuild && tapPort != nil && tapEnabled && desiredMask == currentMask {
            return
        }
        tearDownTapLocked()
        currentMask = desiredMask

        let userInfo = Unmanaged.passUnretained(self).toOpaque()
        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: desiredMask,
            callback: Self.tapCallback,
            userInfo: userInfo
        ) else {
            // 권한 미승인 또는 헤드리스 테스트 환경: 크래시 없이 안전 폴백
            tapPort = nil
            tapEnabled = false
            return
        }

        guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0) else {
            CFMachPortInvalidate(port)
            tapPort = nil
            tapEnabled = false
            return
        }

        tapPort = port
        runLoopSource = source
        tapEnabled = true
        CGEvent.tapEnable(tap: port, enable: true)

        tapThread = EventTapThread(source: source)
    }

    private func tearDownTapLocked() {
        if let port = tapPort {
            CGEvent.tapEnable(tap: port, enable: false)
            CFMachPortInvalidate(port)
        }
        if let source = runLoopSource {
            tapThread?.stop(removing: source)
        }
        tapPort = nil
        runLoopSource = nil
        tapThread = nil
        currentMask = 0
        tapEnabled = false
    }

    // MARK: - C Event Tap Callback

    private static let tapCallback: CGEventTapCallBack = { _, type, event, userInfo in
        guard let userInfo else {
            return Unmanaged.passUnretained(event)
        }
        let hub = Unmanaged<GlobalEventTapHub>.fromOpaque(userInfo).takeUnretainedValue()
        return hub.handleEvent(type: type, event: event)
    }

    private func handleEvent(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            lock.lock()
            let port = tapPort
            lock.unlock()
            if let port {
                CGEvent.tapEnable(tap: port, enable: true)
            }
            return Unmanaged.passUnretained(event)
        }

        let bit = CGEventMask(1) << type.rawValue
        lock.lock()
        let snapshot = subscriptions
        lock.unlock()

        var current: Unmanaged<CGEvent>? = Unmanaged.passUnretained(event)
        for sub in snapshot where (sub.mask & bit) != 0 {
            guard let ev = current?.takeUnretainedValue() else { break }
            current = sub.handler(type, ev)
            if current == nil {
                return nil
            }
        }
        return current
    }
}

/// 이벤트 탭 소스 하나만 돌리는 전용 RunLoop 스레드.
/// 소스는 생성 시점에 고정해 넘긴다. 스레드가 허브의 현재 소스를 뒤늦게 읽으면, 연속 재구성 때
/// 두 스레드가 같은 탭 포트를 동시에 처리해 SkyLight 안에서 이중 해제로 죽는다.
/// 스레드는 허브의 잠금을 잡지 않으므로, 잠금을 쥔 호출자가 준비를 기다려도 교착하지 않는다.
final class EventTapThread: @unchecked Sendable {
    private final class Box: @unchecked Sendable {
        var runLoop: CFRunLoop?
        let source: CFRunLoopSource
        init(source: CFRunLoopSource) { self.source = source }
    }

    let runLoop: CFRunLoop
    let thread: Thread

    init(source: CFRunLoopSource) {
        let box = Box(source: source)
        let ready = DispatchSemaphore(value: 0)
        thread = Thread {
            let current: CFRunLoop = CFRunLoopGetCurrent()
            CFRunLoopAddSource(current, box.source, .commonModes)
            box.runLoop = current
            ready.signal()
            // 소스가 제거되면 RunLoop가 비어 스스로 반환한다.
            CFRunLoopRun()
        }
        thread.name = "app.ezbuilder.modiv.eventtap"
        thread.qualityOfService = .userInteractive
        thread.start()
        ready.wait()
        runLoop = box.runLoop!
    }

    func stop(removing source: CFRunLoopSource) {
        CFRunLoopRemoveSource(runLoop, source, .commonModes)
        CFRunLoopStop(runLoop)
    }
}
