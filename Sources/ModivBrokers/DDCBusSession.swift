import Foundation

/// 한 모니터와 DDC/CI로 주고받는 짧은 대화. 버스가 응답하지 않으면 남은 요청을 보내지 않는다.
///
/// 정상 I2C 호출은 수 ms에 끝난다. 모니터가 응답하지 않으면 호출 하나가 10초 넘게 막힌 뒤 실패하므로,
/// 항목마다 재시도하면 몇 분이 걸린다. 오래 걸린 실패를 한 번 보면 그 대화를 끝낸다.
struct DDCBusSession {
    static let stallThreshold: TimeInterval = 1.0

    let write: (Data) -> Bool
    let read: (Int) -> Data?
    var now: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    var pause: (UInt32) -> Void = { usleep($0) }

    private(set) var isUnresponsive = false

    init(write: @escaping (Data) -> Bool, read: @escaping (Int) -> Data?) {
        self.write = write
        self.read = read
    }

    /// VCP Get. `isUnsupported`가 참인 응답이면 재시도하지 않는다.
    mutating func query<T>(
        _ packet: Data,
        attempts: Int,
        isUnsupported: (Data) -> Bool,
        parse: (Data) -> T?
    ) -> T? {
        let write = self.write, read = self.read
        for attempt in 0..<attempts {
            guard !isUnresponsive else { return nil }
            guard timed({ write(packet) ? true : nil }) != nil else {
                if !isUnresponsive { pause(20_000) }
                continue
            }
            // VESA MCCS 2.2a 표준: VCP Get Write 후 최소 40ms 대기
            pause(40_000)
            if let reply = timed({ read(12) }) {
                if isUnsupported(reply) { return nil }
                if let parsed = parse(reply) { return parsed }
            }
            if attempt + 1 < attempts, !isUnresponsive { pause(20_000) }
        }
        return nil
    }

    /// VCP Set.
    mutating func send(_ packet: Data, attempts: Int) -> Bool {
        let write = self.write
        for attempt in 0..<attempts {
            guard !isUnresponsive else { return false }
            if timed({ write(packet) ? true : nil }) != nil {
                pause(12_000)
                return true
            }
            if attempt + 1 < attempts, !isUnresponsive { pause(18_000) }
        }
        return false
    }

    private mutating func timed<T>(_ call: () -> T?) -> T? {
        let start = now()
        let result = call()
        if result == nil, now() - start >= Self.stallThreshold { isUnresponsive = true }
        return result
    }
}
