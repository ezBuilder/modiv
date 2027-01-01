import Foundation

/// macOS 저수준 프레임워크 12종 플래그십 통합 온디맨드 브로커 허브.
/// 모든 프로퍼티는 각 도메인 브로커의 `shared` 싱글턴과 동일 인스턴스를 가리킨다.
public final class NativeBrokerHub: @unchecked Sendable {
    public static let shared = NativeBrokerHub()
    private let sessions = BrokerSessions(onRevoke: { BrokerXPC.revoke(session: $0) })

    /// Host-owned lifecycle. Never expose session registration to a plugin.
    @discardableResult
    public func registerSession(moduleID: String, runtime: String, allowedCommands: Set<String>) -> UUID? {
        sessions.register(moduleID: moduleID, runtime: runtime, allowedCommands: allowedCommands)
    }

    public func sessionID(for moduleID: String) -> UUID? { sessions.sessionID(for: moduleID) }
    public func revokeSession(moduleID: String) { sessions.revoke(moduleID: moduleID) }

    public func perform(moduleID: String, command: String, arguments: [String: String] = [:]) -> [String: Any] {
        guard let token = sessionID(for: moduleID) else {
            return ["ok": false, "error": "broker_authorization_denied"]
        }
        return perform(session: token, moduleID: moduleID, command: command, arguments: arguments)
    }

    public func perform(session: UUID, moduleID: String, command: String,
                        arguments: [String: String] = [:]) -> [String: Any] {
        sessions.perform(moduleID: moduleID, sessionID: session, command: command, arguments: arguments) {
            if BrokerXPC.supports(command) {
                return BrokerXPC.perform(moduleID: moduleID, session: session, command: command, arguments: arguments)
            }
            return dispatchAuthorized(command: command, arguments: arguments)
        }
    }

    /// Host-only bridge for effects pending migration to a separately signed
    /// service. The effect still requires its own explicit operation grant.
    public func performHostEffect(moduleID: String, command: String, action: () -> Void) -> Bool {
        guard ["effect.copy_clipboard", "effect.system_toggle"].contains(command),
              let token = sessionID(for: moduleID) else { return false }
        let result = sessions.perform(moduleID: moduleID, sessionID: token, command: command, arguments: [:]) {
            action()
            return ["ok": true]
        }
        return result["ok"] as? Bool == true
    }

    public enum RoutingError: Error { case deniedOrMalformed }

    public func performDecodable<T: Decodable>(moduleID: String, command: String,
                                               arguments: [String: String] = [:], as: T.Type) throws -> T {
        let result = perform(moduleID: moduleID, command: command, arguments: arguments)
        guard result["ok"] as? Bool == true, let encoded = result["payload"] as? String,
              let data = Data(base64Encoded: encoded) else { throw RoutingError.deniedOrMalformed }
        return try JSONDecoder().decode(T.self, from: data)
    }

    // #1 Clipboard Pro
    public var clipboard: ClipboardProBroker { ClipboardProBroker.shared }
    // #2 System Monitor & Privacy
    public var telemetry: MachTelemetryBroker { MachTelemetryBroker.shared }
    public var privacy: HardwarePrivacyMonitor { HardwarePrivacyMonitor.shared }
    // #3 Deep Cleaner & Disk Map
    public var cleaner: CleanerAuditBroker { CleanerAuditBroker.shared }
    public var diskMap: DiskMapScanner { DiskMapScanner.shared }
    // #4 Capture, OCR & Media Optimizer
    public var capture: VisionCaptureBroker { VisionCaptureBroker.shared }
    public var mediaOptimizer: MediaOptimizerBroker { MediaOptimizerBroker.shared }
    // #5 Notch Hub, Drop Shelf & MenuBar Manager
    public var shelf: NotchShelfBroker { NotchShelfBroker.shared }
    public var menuBar: MenuBarManagerBroker { MenuBarManagerBroker.shared }
    // #6 Display & DDC Pro
    public var display: DisplayBroker { DisplayBroker.shared }
    public var displayDDC: DisplayDDCAdapter { DisplayDDCAdapter.shared }
    // #7 Audio Mixer & AirPods Guard
    public var audio: AudioBroker { AudioBroker.shared }
    public var audioProcessTap: AudioProcessTapEngine { AudioProcessTapEngine.shared }
    // #8 Battery Guard & Power
    public var power: PowerBroker { PowerBroker.shared }
    // #9 Window Studio & Live Switcher
    public var window: WindowBroker { WindowBroker.shared }
    public var windowSwitcher: WindowSwitcherEngine { WindowSwitcherEngine.shared }
    // #10 Calendar, MeetingBar & Soundscape
    public var calendar: CalendarFocusBroker { CalendarFocusBroker.shared }
    public var soundscape: SoundscapeEngine { SoundscapeEngine.shared }
    // #11 Input & Pointer Precision
    public var input: InputSourceBroker { InputSourceBroker.shared }
    public var pointerInertia: PointerInertiaEngine { PointerInertiaEngine.shared }
    // #12 DevOps Local Control & Docker
    public var devOps: DevOpsBroker { DevOpsBroker.shared }
    public var docker: DockerSocketClient { DockerSocketClient.shared }
    // #13 MX Master Pro & HID++ 2.0 (Logi Options+ Replacement)
    public var logiHID: LogitechHIDPPBroker { LogitechHIDPPBroker.shared }
    public var mxMouse: MXPointerScrollEngine { MXPointerScrollEngine.shared }
    // #14 ~ #26 Wave 1-4 Global Flagships
    public var autoFolder: AutoFolderBroker { AutoFolderBroker.shared }
    public var expander: TextExpanderBroker { TextExpanderBroker.shared }
    public var soulver: SmartMathEngine { SmartMathEngine.shared }
    public var presenter: PresenterOverlayBroker { PresenterOverlayBroker.shared }
    public var wellness: WellnessStudioBroker { WellnessStudioBroker.shared }
    public var timeTrack: TimeTrackerBroker { TimeTrackerBroker.shared }
    public var netGuard: NetGuardBroker { NetGuardBroker.shared }
    public var linkRouter: LinkRouterBroker { LinkRouterBroker.shared }
    public var pdfStudio: PDFStudioBroker { PDFStudioBroker.shared }
    public var mediaConv: MediaArchiveBroker { MediaArchiveBroker.shared }
    public var popActions: PopActionsBroker { PopActionsBroker.shared }
    public var voiceNote: VoiceNoteBroker { VoiceNoteBroker.shared }
    public var dialogJump: DialogJumpBroker { DialogJumpBroker.shared }
    // Built-in Host Quick Toggles
    public var system: SystemToggleBroker { Self.sharedSystem }

    private static let sharedSystem = SystemToggleBroker(powerBroker: .shared)
    public init() {}

    /// 현재 Modiv 프로세스의 실제 phys_footprint(바이트) 조회
    public func hostFootprintBytes() -> UInt64 {
        telemetry.hostFootprintBytes()
    }

    /// 통합 명령 라우터 (Capability-Gated 샌드박스 브리지 및 호환 테스트 진입점)
    @available(*, deprecated, message: "Use perform with an active host-issued module session")
    public func execute(command: String, arguments: [String: String] = [:]) -> [String: Any] {
        ["ok": false, "error": "missing_broker_session"]
    }

    private func dispatchAuthorized(command: String, arguments: [String: String]) -> [String: Any] {
        if command.hasPrefix("telemetry.") {
            return telemetry.execute(command: command, arguments: arguments)
        }
        if command.hasPrefix("audio.") {
            return audio.execute(command: command, arguments: arguments)
        }
        if command.hasPrefix("display.") {
            return display.execute(command: command, arguments: arguments)
        }
        if command.hasPrefix("window.") {
            return window.execute(command: command, arguments: arguments)
        }
        if command.hasPrefix("power.") {
            return power.execute(command: command, arguments: arguments)
        }
        if command.hasPrefix("capture.") {
            return capture.execute(command: command, arguments: arguments)
        }
        if command.hasPrefix("input.") {
            return input.execute(command: command, arguments: arguments)
        }
        if command.hasPrefix("system.") {
            return system.execute(command: command, arguments: arguments)
        }
        if command.hasPrefix("cleaner.") {
            return cleaner.execute(command: command, arguments: arguments)
        }
        if command.hasPrefix("devports.") || command.hasPrefix("aiquota.") {
            return devOps.execute(command: command, arguments: arguments)
        }
        if command.hasPrefix("mxmouse.") {
            return mxMouse.execute(command: command, arguments: arguments)
        }
        if command.hasPrefix("autofolder.") { return autoFolder.execute(command: command, arguments: arguments) }
        if command.hasPrefix("expander.") { return expander.execute(command: command, arguments: arguments) }
        if command.hasPrefix("soulver.") { return soulver.execute(command: command, arguments: arguments) }
        if command.hasPrefix("presenter.") { return presenter.execute(command: command, arguments: arguments) }
        if command.hasPrefix("wellness.") { return wellness.execute(command: command, arguments: arguments) }
        if command.hasPrefix("timetrack.") { return timeTrack.execute(command: command, arguments: arguments) }
        if command.hasPrefix("netguard.") { return netGuard.execute(command: command, arguments: arguments) }
        if command.hasPrefix("linkrouter.") { return linkRouter.execute(command: command, arguments: arguments) }
        if command.hasPrefix("pdfstudio.") { return pdfStudio.execute(command: command, arguments: arguments) }
        if command.hasPrefix("mediaconv.") { return mediaConv.execute(command: command, arguments: arguments) }
        if command.hasPrefix("popactions.") { return popActions.execute(command: command, arguments: arguments) }
        if command.hasPrefix("voicenote.") { return voiceNote.execute(command: command, arguments: arguments) }
        if command.hasPrefix("dialogjump.") { return dialogJump.execute(command: command, arguments: arguments) }
        if command.hasPrefix("transfer.") {
            return executeTransferCommand(command)
        }
        if command.hasPrefix("menubar.") {
            return executeMenuBarCommand(command)
        }
        if command.hasPrefix("shelf.") {
            return executeShelfCommand(command)
        }
        if command.hasPrefix("meeting.") {
            return executeMeetingCommand(command)
        }
        if command.hasPrefix("clipboard.") {
            return [
                "ok": true,
                "count": clipboard.totalCount(),
                "pure_paste": clipboard.purePasteDefault
            ]
        }
        return ["ok": false, "error": "unknown_broker_command", "command": command]
    }

    private func executeTransferCommand(_ command: String) -> [String: Any] {
        let interfaces = shelf.lanInterfaces()
        let primary = interfaces.first?.ipAddress ?? "127.0.0.1"
        let mapped: [[String: Any]] = interfaces.enumerated().map { idx, iface in
            ["name": iface.interfaceName, "address": iface.ipAddress, "is_primary": idx == 0]
        }
        return [
            "ok": true,
            "command": command,
            "primary_ip": primary,
            "interfaces": mapped
        ]
    }

    private func executeMenuBarCommand(_ command: String) -> [String: Any] {
        let geo = menuBar.measureNotchGeometry()
        return [
            "ok": true,
            "command": command,
            "has_notch": geo.hasNotch,
            "left_safe_width": Int(geo.leftSafeWidth.rounded()),
            "right_safe_width": Int(geo.rightSafeWidth.rounded()),
            "screen_width": Int(geo.screenWidth.rounded())
        ]
    }

    private func executeShelfCommand(_ command: String) -> [String: Any] {
        switch command {
        case "shelf.clear":
            shelf.clearItems()
            return ["ok": true, "count": 0]
        default:
            let items = shelf.itemsSnapshot()
            return ["ok": true, "count": items.count, "total_bytes": shelf.totalReferencedBytes()]
        }
    }

    private func executeMeetingCommand(_ command: String) -> [String: Any] {
        let events = calendar.fetchUpcomingEvents(hoursAhead: 24)
        return [
            "ok": true,
            "command": command,
            "authorized": calendar.isCalendarAuthorized(),
            "upcoming_count": events.count
        ]
    }
}
