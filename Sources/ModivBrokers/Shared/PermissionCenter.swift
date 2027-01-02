import AppKit
import ApplicationServices
import AVFoundation
import CoreGraphics
import EventKit
import Foundation
import IOKit.hid
import Speech

/// Modiv 플래그십 26종이 사용하는 macOS TCC 권한 9종 열거형.
public enum TCCPermissionKind: String, CaseIterable, Sendable, Identifiable {
    case accessibility
    case inputMonitoring
    case screenRecording
    case audioCapture
    case calendar
    case camera
    case microphone
    case speechRecognition
    case fullDiskAccess

    public var id: String { rawValue }

    /// 첫 설치 시 가장 먼저 권장되는 핵심 3대 시스템 권한 여부
    public var isCoreRecommended: Bool {
        switch self {
        case .accessibility, .inputMonitoring, .screenRecording:
            return true
        default:
            return false
        }
    }

    /// macOS에서 권한 변경 후 앱 재시작 시 확실히 반영되는 권한 여부
    public var requiresAppRestart: Bool {
        switch self {
        case .screenRecording, .inputMonitoring, .fullDiskAccess, .audioCapture:
            return true
        default:
            return false
        }
    }

    public var settingsURL: URL {
        let raw: String
        switch self {
        case .accessibility:
            raw = "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        case .inputMonitoring:
            raw = "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent"
        case .screenRecording:
            raw = "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
        case .audioCapture:
            raw = "x-apple.systempreferences:com.apple.preference.security?Privacy_AudioCapture"
        case .calendar:
            raw = "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars"
        case .camera:
            raw = "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera"
        case .microphone:
            raw = "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone"
        case .speechRecognition:
            raw = "x-apple.systempreferences:com.apple.preference.security?Privacy_SpeechRecognition"
        case .fullDiskAccess:
            raw = "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles"
        }
        return URL(string: raw)!
    }

    public var iconSymbol: String {
        switch self {
        case .accessibility: return "hand.raised.fill"
        case .inputMonitoring: return "keyboard"
        case .screenRecording: return "rectangle.dashed.badge.record"
        case .audioCapture: return "waveform.badge.mic"
        case .calendar: return "calendar"
        case .camera: return "camera.fill"
        case .microphone: return "mic.fill"
        case .speechRecognition: return "captions.bubble.fill"
        case .fullDiskAccess: return "internaldrive.fill"
        }
    }

    public var titleKo: String {
        switch self {
        case .accessibility: return "손쉬운 사용"
        case .inputMonitoring: return "입력 모니터링"
        case .screenRecording: return "화면 및 시스템 오디오 녹화"
        case .audioCapture: return "시스템 오디오 캡처"
        case .calendar: return "캘린더 전체 접근"
        case .camera: return "카메라"
        case .microphone: return "마이크"
        case .speechRecognition: return "음성 인식"
        case .fullDiskAccess: return "전체 디스크 접근"
        }
    }

    public var titleEn: String {
        switch self {
        case .accessibility: return "Accessibility"
        case .inputMonitoring: return "Input Monitoring"
        case .screenRecording: return "Screen Recording"
        case .audioCapture: return "System Audio Capture"
        case .calendar: return "Full Calendar Access"
        case .camera: return "Camera"
        case .microphone: return "Microphone"
        case .speechRecognition: return "Speech Recognition"
        case .fullDiskAccess: return "Full Disk Access"
        }
    }

    public var usedByKo: String {
        switch self {
        case .accessibility: return "윈도우 스냅 · 한영 · 팝업 · 대화상자"
        case .inputMonitoring: return "MX 마우스 · 텍스트 확장 · 키캐스터"
        case .screenRecording: return "캡처 · OCR · 창 썸네일 · 스포이드"
        case .audioCapture: return "앱별 오디오 믹서 · 10밴드 EQ"
        case .calendar: return "회의 1분 전 알림 · 원클릭 참가"
        case .camera: return "즉석 웹캠 거울 (닫힘 시 즉시 소등)"
        case .microphone: return "온디바이스 실시간 음성 받아쓰기"
        case .speechRecognition: return "오프라인 음성 전사 · SRT/VTT 자막"
        case .fullDiskAccess: return "Mac 클리너 · 디스크 맵 · 보안 감사"
        }
    }

    public var usedByEn: String {
        switch self {
        case .accessibility: return "Window Snap, Caret IME & Pop Actions"
        case .inputMonitoring: return "MX Mouse, Text Expander & KeyCastr"
        case .screenRecording: return "Capture, OCR, Switcher & Color Picker"
        case .audioCapture: return "Per-App Audio Mixer & 10-Band EQ"
        case .calendar: return "Meeting Alerts & One-Click Join"
        case .camera: return "Instant Mirror (0ms LED off)"
        case .microphone: return "On-Device Live Voice Dictation"
        case .speechRecognition: return "Offline Transcription & SRT/VTT"
        case .fullDiskAccess: return "Cleaner, Disk Map & Security Audit"
        }
    }

    public var detailKo: String {
        switch self {
        case .accessibility:
            return "창 스냅·커서 옆 한영 배지·선택 텍스트 팝업·대화상자 점프에 사용합니다."
        case .inputMonitoring:
            return "MX 마우스 버튼·외장 휠 관성·텍스트 확장·단축키 HUD에 사용합니다."
        case .screenRecording:
            return "스크린샷·Vision OCR·열린 창 실시간 썸네일 스위처에 사용합니다."
        case .audioCapture:
            return "가상 드라이버 없이 앱별 볼륨 믹서(ProcessTap)를 구동하는 데 사용합니다."
        case .calendar:
            return "다음 회의 카운트다운·미팅 1분 전 알림·미니 달력에 사용합니다."
        case .camera:
            return "즉석 웹캠 거울 프리뷰에만 사용하며 창을 닫으면 즉시 소등됩니다."
        case .microphone:
            return "100% 온디바이스 실시간 음성 받아쓰기에만 사용하며 외부 전송은 0 B입니다."
        case .speechRecognition:
            return "Apple 온디바이스 음성 엔진으로 SRT/VTT 자막을 로컬 생성합니다."
        case .fullDiskAccess:
            return "보호 영역 캐시·잔여물 정밀 감사에 사용하며 미승인 시 일반 스캔으로 폴백합니다."
        }
    }

    public var detailEn: String {
        switch self {
        case .accessibility:
            return "Used for window snapping, caret IME badge, Pop Actions, and Dialog Jump."
        case .inputMonitoring:
            return "Used for MX Mouse buttons, smooth wheel inertia, Text Expander, and KeyCastr."
        case .screenRecording:
            return "Used for ScreenCaptureKit shots, Vision OCR, and live window thumbnails."
        case .audioCapture:
            return "Used for native per-app ProcessTap volume mixing without virtual drivers."
        case .calendar:
            return "Used for upcoming meeting alerts, one-click join links, and the mini calendar."
        case .camera:
            return "Used only for instant mirror preview with 0ms LED shutoff on close."
        case .microphone:
            return "Used for 100% on-device live dictation with zero cloud uploads."
        case .speechRecognition:
            return "Used for offline Apple Speech transcription and SRT/VTT subtitle export."
        case .fullDiskAccess:
            return "Used for deep protected library audits. Standard home cleanup works without it."
        }
    }
}

public enum TCCPermissionState: String, Sendable, Equatable {
    case granted
    case denied
    case notDetermined
    case unavailable
}

public struct TCCPermissionStatus: Identifiable, Sendable, Equatable {
    public let kind: TCCPermissionKind
    public let state: TCCPermissionState
    public let settingsURL: URL
    public let iconSymbol: String
    public let titleKo: String
    public let titleEn: String
    public let detailKo: String
    public let detailEn: String
    public let usedByKo: String
    public let usedByEn: String

    public var id: String { kind.rawValue }
    public var isGranted: Bool { state == .granted }

    public init(kind: TCCPermissionKind, state: TCCPermissionState) {
        self.kind = kind
        self.state = state
        self.settingsURL = kind.settingsURL
        self.iconSymbol = kind.iconSymbol
        self.titleKo = kind.titleKo
        self.titleEn = kind.titleEn
        self.detailKo = kind.detailKo
        self.detailEn = kind.detailEn
        self.usedByKo = kind.usedByKo
        self.usedByEn = kind.usedByEn
    }
}

/// TCC 권한 9종 통합 상태 진단 및 시스템 설정 딥링크 관리자.
public final class PermissionCenter: @unchecked Sendable {
    public static let shared = PermissionCenter()

    public init() {}

    /// 지정 권한의 현재 상태를 비침습적(시스템 팝업 없음)으로 조회한다.
    public func status(for kind: TCCPermissionKind) -> TCCPermissionStatus {
        TCCPermissionStatus(kind: kind, state: checkState(for: kind))
    }

    /// TCC 9종 전체 상태 스냅샷을 반환한다.
    public func allStatuses() -> [TCCPermissionStatus] {
        TCCPermissionKind.allCases.map { status(for: $0) }
    }

    public func isGranted(_ kind: TCCPermissionKind) -> Bool {
        checkState(for: kind) == .granted
    }

    /// macOS 27.3+ "모든 앱" 접근성(Accessibility) 권한 여부를 확인한다.
    /// 하위 macOS에서는 `MenuBarAXTrustChecker`가 `AXIsProcessTrusted()`로 안전 폴백한다.
    public var isAccessibilityAllApplicationsTrusted: Bool {
        MenuBarAXTrustChecker.isAllApplicationsTrusted()
    }

    /// 테스트 가능한 심볼 리졸버 주입 버전의 전체 앱 접근성 권한 확인.
    public func isAccessibilityAllApplicationsTrusted(
        symbolResolver: (String) -> String?
    ) -> Bool {
        MenuBarAXTrustChecker.isAllApplicationsTrusted(symbolResolver: symbolResolver)
    }

    /// macOS 27.3+ "모든 앱" 접근성 권한을 요청한다(하위 OS 안전 폴백 포함).
    @discardableResult
    public func requestAccessibilityAllApplicationsTrust(openSettings: Bool = false) -> Bool {
        MenuBarAXTrustChecker.requestAllApplicationsTrust(openSettings: openSettings)
    }

    /// 권한 요청(명시적 사용자 클릭 시에만 호출).
    /// - 이미 거부(`.denied`)된 권한은 macOS가 팝업을 다시 띄우지 않으므로 즉시 해당 시스템 설정 패널을 연다.
    /// - 미결정(`.notDetermined`) 권한은 네이티브 허용 팝업을 띄우고, 팝업이 차단되거나 거부되면 시스템 설정으로 안내한다.
    @discardableResult
    public func request(_ kind: TCCPermissionKind, prompt: Bool = true) async -> TCCPermissionState {
        let current = checkState(for: kind)
        guard prompt else { return current }
        if current == .granted { return .granted }

        await MainActor.run {
            NSApp.activate(ignoringOtherApps: true)
        }

        switch kind {
        case .accessibility:
            let ok = MenuBarAXTrustChecker.requestAllApplicationsTrust(openSettings: false)
            if !ok { openSystemSettings(for: .accessibility) }
            return ok ? .granted : .denied

        case .screenRecording:
            let ok = CGRequestScreenCaptureAccess()
            if !ok { openSystemSettings(for: .screenRecording) }
            return ok ? .granted : .denied

        case .inputMonitoring:
            let ok = IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
            if !ok { openSystemSettings(for: .inputMonitoring) }
            return ok ? .granted : .denied

        case .calendar:
            if current == .denied {
                openSystemSettings(for: .calendar)
                return .denied
            }
            let store = EKEventStore()
            if #available(macOS 14.0, *) {
                let granted = (try? await store.requestFullAccessToEvents()) ?? false
                if !granted { openSystemSettings(for: .calendar) }
                return granted ? .granted : .denied
            } else {
                openSystemSettings(for: .calendar)
                return checkState(for: .calendar)
            }

        case .camera:
            if current == .denied {
                openSystemSettings(for: .camera)
                return .denied
            }
            let granted = await AVCaptureDevice.requestAccess(for: .video)
            if !granted { openSystemSettings(for: .camera) }
            return granted ? .granted : .denied

        case .microphone:
            if current == .denied {
                openSystemSettings(for: .microphone)
                return .denied
            }
            let granted = await AVCaptureDevice.requestAccess(for: .audio)
            if !granted { openSystemSettings(for: .microphone) }
            return granted ? .granted : .denied

        case .speechRecognition:
            if current == .denied {
                openSystemSettings(for: .speechRecognition)
                return .denied
            }
            let auth = await withCheckedContinuation { cont in
                SFSpeechRecognizer.requestAuthorization { status in
                    cont.resume(returning: status)
                }
            }
            if auth != .authorized { openSystemSettings(for: .speechRecognition) }
            return auth == .authorized ? .granted : .denied

        case .audioCapture, .fullDiskAccess:
            openSystemSettings(for: kind)
            return checkState(for: kind)
        }
    }

    /// macOS 시스템 설정의 정확한 개인정보 보호 패널로 딥링크 이동한다.
    public func openSystemSettings(for kind: TCCPermissionKind) {
        let url = kind.settingsURL
        if Thread.isMainThread {
            NSWorkspace.shared.open(url)
        } else {
            DispatchQueue.main.async {
                NSWorkspace.shared.open(url)
            }
        }
    }

    private func checkState(for kind: TCCPermissionKind) -> TCCPermissionState {
        switch kind {
        case .accessibility:
            return MenuBarAXTrustChecker.isAllApplicationsTrusted() ? .granted : .denied

        case .screenRecording:
            return CGPreflightScreenCaptureAccess() ? .granted : .denied

        case .inputMonitoring:
            let access = IOHIDCheckAccess(kIOHIDRequestTypeListenEvent)
            switch access {
            case kIOHIDAccessTypeGranted: return .granted
            case kIOHIDAccessTypeDenied: return .denied
            default: return .notDetermined
            }

        case .calendar:
            let auth = EKEventStore.authorizationStatus(for: .event)
            if #available(macOS 14.0, *) {
                switch auth {
                case .fullAccess: return .granted
                case .notDetermined: return .notDetermined
                case .writeOnly, .denied, .restricted: return .denied
                @unknown default: return .denied
                }
            } else {
                switch auth {
                case .authorized: return .granted
                case .notDetermined: return .notDetermined
                default: return .denied
                }
            }

        case .camera:
            switch AVCaptureDevice.authorizationStatus(for: .video) {
            case .authorized: return .granted
            case .notDetermined: return .notDetermined
            default: return .denied
            }

        case .microphone:
            switch AVCaptureDevice.authorizationStatus(for: .audio) {
            case .authorized: return .granted
            case .notDetermined: return .notDetermined
            default: return .denied
            }

        case .speechRecognition:
            switch SFSpeechRecognizer.authorizationStatus() {
            case .authorized: return .granted
            case .notDetermined: return .notDetermined
            default: return .denied
            }

        case .fullDiskAccess:
            return probeFullDiskAccess() ? .granted : .denied

        case .audioCapture:
            if #available(macOS 14.2, *) {
                return CGPreflightScreenCaptureAccess() ? .granted : .notDetermined
            }
            return .unavailable
        }
    }

    private func probeFullDiskAccess() -> Bool {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let protectedTargets = [
            home.appendingPathComponent("Library/Safari"),
            home.appendingPathComponent("Library/Mail"),
            URL(fileURLWithPath: "/Library/Application Support/com.apple.TCC/TCC.db")
        ]
        for url in protectedTargets where FileManager.default.fileExists(atPath: url.path) {
            if FileManager.default.isReadableFile(atPath: url.path) {
                return true
            }
        }
        return false
    }
}
