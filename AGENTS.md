# Modiv Project Agent Rules

## 1. 검증 하네스 커서 비점유 원칙 (N397)
- `Sources/Modiv/Diagnostics*.swift` 및 모든 테스트/검증 코드에서 하드웨어 커서를 뺏거나 전역 이벤트를 주입하는 API 사용을 **전면 금지**한다:
  - 금지: `.cghidEventTap`, `.cgSessionEventTap`, `CGWarpMouseCursorPosition`, `cliclick`, `/usr/bin/osascript` 마우스/키보드 조작, `NSApp.activate(ignoringOtherApps: true)`.
  - 대신 대상 `NSWindow`에 `NSEvent(mouseEventWithType:...)` / `NSEvent.keyEvent(...)`를 만들어 `NSApp.sendEvent(event)`로 전달하고, 전역 단축키 검증은 `CarbonGlobalHotKeyManager.shared.dispatchRegisteredHotKeyForTesting(...)`를 사용한다.
  - 실마우스 검증이 필요한 경우 유휴 원격 맥북(`ezBuilder-MacBook-Pro.local`)에서만 수행한다.
  - 재발 방지 단위 시험: `Tests/ModivCoreTests/FloatingPanelGeometryTests.swift`의 `testVerificationHarnessesNeverHijackHardwareCursor()`.
  - 제품 기능(`PointerInertiaEngine`, `MXPointerScrollEngine`, `MXChordingAndCursorSnap`, `ClipboardProBroker`, `TextExpanderBroker`)의 `.cghidEventTap`은 범위 밖이며 건드리지 않는다.

## 2. 플로팅 패널 창 이동 공통 기반
- 모든 이동 가능 플로팅 패널은 `ModivFloatingPanel` + `ModivFloatingHostingView`를 통해 일원화한다(`setHostingContent(_:)` 사용, raw `NSHostingView` 직접 대입 금지).
- 이동 정책의 단일 진실 원천(SSOT)은 `FloatingPanelPolicy`(`Sources/ModivBrokers/FloatingPanelGeometry.swift`)이며, `NotchBox`처럼 노치 상단에 밀착 고정되는 창만 `isMovable = false`를 유지한다.
- Swift 빌드/시험은 반드시 `lockf -k /tmp/modiv-mac-build.lock`으로 직렬화한다.
