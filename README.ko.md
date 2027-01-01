<div align="center">

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/banner-dark.svg" />
  <source media="(prefers-color-scheme: light)" srcset="docs/assets/banner-light.svg" />
  <img src="docs/assets/banner-dark.svg" alt="Modiv — 26종 네이티브 macOS 플래그십 플랫폼" width="100%" />
</picture>

<br />

**[English](README.md)** &nbsp;|&nbsp; **한국어** &nbsp;|&nbsp; **[日本語](README.ja.md)** &nbsp;|&nbsp; **[简体中文](README.zh-CN.md)**

<br />

[![GitHub Stars](https://img.shields.io/github/stars/ezBuilder/modiv?style=for-the-badge&color=F59E0B&label=GitHub%20Star)](https://github.com/ezBuilder/modiv/stargazers)
[![Latest Release](https://img.shields.io/github/v/release/ezBuilder/modiv?style=for-the-badge&color=2563EB&label=Release)](https://github.com/ezBuilder/modiv/releases/latest)
[![License: GPL v3](https://img.shields.io/badge/License-GPLv3-0EA5E9?style=for-the-badge)](LICENSE)
[![macOS](https://img.shields.io/badge/macOS-14.0%2B_Apple_Silicon_%2F_Intel-0F172A?style=for-the-badge)](https://github.com/ezBuilder/modiv/releases)
[![Swift & Rust](https://img.shields.io/badge/Swift_5.10_+_Rust-1D4ED8?style=for-the-badge)](Package.swift)
[![Languages](https://img.shields.io/badge/다국어-10개국어_지원-334155?style=for-the-badge)](#다국어-지원-10개국어)
[![Sponsors](https://img.shields.io/badge/후원-GitHub_Sponsors-DB2777?style=for-the-badge)](https://github.com/sponsors/ezBuilder)

<br />

[최신 DMG 다운로드](https://github.com/ezBuilder/modiv/releases/latest) &nbsp;&middot;&nbsp;
[GitHub Star 누르기](https://github.com/ezBuilder/modiv) &nbsp;&middot;&nbsp;
[26종 스튜디오](#26종-네이티브-플래그십-스튜디오) &nbsp;&middot;&nbsp;
[권한 · 프라이버시 투명성](docs/PERMISSIONS.md) &nbsp;&middot;&nbsp;
[신규 모듈 신청](https://github.com/ezBuilder/modiv/issues/new?template=module-request.yml) &nbsp;&middot;&nbsp;
[버그 신고](https://github.com/ezBuilder/modiv/issues/new?template=bug-report.yml)

<br />

> **Modiv가 유료 Mac 앱을 하나라도 대체했거나 RAM을 아껴주었다면 우측 상단 `Star`를 한 번 눌러주세요 — 1초면 Modiv를 계속 100% 무료 GPL-3.0 오픈소스로 유지하고 더 많은 Mac 사용자에게 알리는 데 큰 힘이 됩니다.**

<br />

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/hero-home-dark.png" />
  <source media="(prefers-color-scheme: light)" srcset="docs/assets/hero-home-light.png" />
  <img src="docs/assets/hero-home-dark.png" alt="Modiv 자율 배치 Bento 대시보드" width="100%" />
</picture>

</div>

---

## 30초 초간단 설치 방법 (개발 지식 불필요)

1. **다운로드**: **[최신 릴리스 페이지](https://github.com/ezBuilder/modiv/releases/latest)**로 이동해 아래 **Assets** 목록에서 **`Modiv-1.0.2-arm64.dmg`**를 클릭해 받으세요 *(주의: `Source code (zip)`이나 `.sha256` 파일이 아닙니다)*.
2. **설치**: 내려받은 `.dmg` 파일을 더블클릭한 뒤 **Modiv** 아이콘을 **응용 프로그램(`Applications`)** 폴더로 드래그하세요.
3. **실행**: 응용 프로그램에서 **Modiv**를 실행하고 필요한 권한을 허용하세요. 자동 앱 설치는 서명 및 복구 검증이 끝날 때까지 비활성화됩니다. [업데이트 복구](docs/RECOVERY.md)를 확인하세요.

> **macOS 첫 실행 안내**: 설치할 릴리스의 서명을 확인하세요. 개발 빌드는 임시 서명될 수 있습니다. [권한 안내](docs/PERMISSIONS.md)를 확인하세요.

---

## 왜 Modiv인가?

대부분의 Mac 사용자는 클립보드, 창 스냅, 외장 모니터 DDC 밝기, MX Master 마우스 제어, 배터리 보호, 디스크 정리, 앱별 오디오 믹서를 위해 **10~20개의 상주 앱과 백그라운드 데몬**을 따로 설치합니다. 그 결과 **연간 $1,227 이상**의 비용과 수 GB의 메모리가 낭비되고, 삭제 후에도 `~/Library` 곳곳에 `.plist` 잔여물이 남습니다.

**Modiv**는 전 세계 인기 상용·오픈소스 유틸리티 **36종**을 단 하나의 투명한 **100% 무료 GPL-3.0 Swift + Rust 네이티브 앱**으로 통합했습니다.

<div align="center">
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/benchmark-dark.svg" />
  <source media="(prefers-color-scheme: light)" srcset="docs/assets/benchmark-light.svg" />
  <img src="docs/assets/benchmark-dark.svg" alt="메모리 점유율 실측 비교 — Modiv vs 개별 유틸리티" width="100%" />
</picture>
</div>

<br />

| 비교 항목 | 기존 개별 유틸리티 20~36종 설치 | **Modiv (모디브)** |
| --- | ---: | ---: |
| **상주 백그라운드 데몬** | 12~20개+ (예: Logi Options+ 단독 829 MB) | **선택형 단일 코어 엔진 1개** (창을 닫아도 실행 가능) |
| **실측 메모리 (`phys_footprint`)** | 1.5 GB ~ 3.0 GB+ | **약 47 MB** |
| **모듈 삭제 시 잔여 파일** | `~/Library/Preferences`, `Caches` 산재 | **측정 범위의 삭제 결과 표시** ([복구](docs/RECOVERY.md)) |
| **네트워크 · 프라이버시** | 클라우드 계정 · 텔레메트리 강제 | **앱·모듈·커뮤니티 자동 확인은 동의 필요** |
| **연간 소프트웨어 비용** | **$1,227 / 년** | **$0 영구 무료 (GNU GPL-3.0)** |
| **업데이트 및 무결성** | 앱마다 제각각인 백그라운드 업데이터 | **수동 릴리스 확인 · 자동 설치 비활성화** |

---

## 공식 큐레이션 스토어 · 공지 게시판 · 업데이트

필요한 스튜디오만 원클릭으로 설치하거나 **Mac 필수 스타터 팩 · 개발자 프로 팩 · 하드웨어 데스크셋업 팩 · 크리에이터 집중 팩**을 한 번에 설치할 수 있습니다. 모듈 삭제 후 측정된 잔여 항목과 미완료 작업을 확인할 수 있습니다. [백업 및 복구](docs/RECOVERY.md)를 참고하세요.

- **앱 업데이트**: 릴리스를 수동으로 확인할 수 있습니다. 자동 설치는 서명 및 복구 검증이 끝날 때까지 비활성화됩니다.
- **2패널 페이징 공지 · 체인지로그 게시판**: 타이틀바 종 아이콘에서 검색·카테고리 필터·페이지네이션·장문 체인지로그 전문을 바로 열람할 수 있습니다.
- **원클릭 버그 신고 · 신규 모듈 신청**: 사이드바 `[지원]` 및 각 모듈 헤더에서 macOS·칩셋·모듈 버전이 자동 입력된 접수 창을 즉시 열 수 있습니다.

<div align="center">
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/store-26-dark.png" />
  <source media="(prefers-color-scheme: light)" srcset="docs/assets/store-26-light.png" />
  <img src="docs/assets/store-26-dark.png" alt="Modiv 공식 26종 플래그십 스토어" width="100%" />
</picture>
</div>

스크린샷은 화면 예시이며 독립적인 보안 검증을 의미하지 않습니다.

---

## 핵심 플래그십 하이라이트

<table>
  <tr>
    <td width="50%">
      <img src="docs/assets/studio-mxmouse.png" alt="MX 마우스 프로 스튜디오" width="100%" />
      <p align="center"><strong>#13 MX 마우스 프로 (HID++ 2.0)</strong><br />Logi Options+ 없이 MX Master 3/3S 하드웨어 DPI · MagSpeed SmartShift 동기화 · 저속 10x 스크롤 부스트 · 5방향 엄지 제스처 1:1 정밀 제어</p>
    </td>
    <td width="50%">
      <img src="docs/assets/studio-display.png" alt="디스플레이 DDC 프로 스튜디오" width="100%" />
      <p align="center"><strong>#6 디스플레이 DDC 프로 (Apple Silicon IOAVService)</strong><br />모니터 1:1 버스 매칭, 실측 VCP 밝기·명암·음량 동기화, RGB 게인, ColorSync ICC, HDR 토글, 회전·미러링 및 모니터 공장 초기화</p>
    </td>
  </tr>
  <tr>
    <td width="50%">
      <img src="docs/assets/studio-clipboard.png" alt="클립보드 프로 스튜디오" width="100%" />
      <p align="center"><strong>#1 클립보드 프로 (SQLite FTS5 · Vision OCR)</strong><br />멀티 UTI 핀보드, 0.4ms FTS5 즉시 검색, Pure Paste, UTM 자동 세탁, 온디바이스 OCR 및 지원되는 비밀번호 앱 필터링. 클립보드 기록은 명시적으로 켜기 전까지 꺼져 있습니다.</p>
    </td>
    <td width="50%">
      <img src="docs/assets/studio-stats.png" alt="시스템 모니터 프로 스튜디오" width="100%" />
      <p align="center"><strong>#2 시스템 모니터 프로 (Apple Silicon 텔레메트리)</strong><br />P/E 코어별 실시간 부하 매트릭스, IOReport SoC 전력(CPU/GPU/ANE), 열 상태, 네트워크·SSD I/O 및 마이크·웹캠 프라이버시 감시</p>
    </td>
  </tr>
  <tr>
    <td width="50%">
      <img src="docs/assets/studio-cleaner.png" alt="Mac 클리너 및 60fps Sunburst 디스크 맵" width="100%" />
      <p align="center"><strong>#3 Mac 클리너 · 60fps Sunburst 디스크 맵</strong><br />실시간 방사형 용량 시각화, 심볼릭 링크 안전 정규화 정리, 고아 LaunchAgent·백그라운드 헬퍼 완전 제거 및 휴지통 Sentinel</p>
    </td>
    <td width="50%">
      <img src="docs/assets/announcements-board.png" alt="공지사항 및 체인지로그 게시판" width="100%" />
      <p align="center"><strong>2패널 페이징 공지 · 체인지로그 게시판</strong><br />검색, 카테고리 필터, 번호 페이지네이션, 장문 체인지로그 전문 리더와 원클릭 본문 복사를 지원하는 전용 게시판</p>
    </td>
  </tr>
</table>

---

## 26종 네이티브 플래그십 스튜디오

### 생산성 · 워크플로우
| # | 플래그십 스튜디오 | 대체 상용 · 오픈소스 앱 | 핵심 macOS 네이티브 기술 | 연간 절감 |
| ---: | --- | --- | --- | ---: |
| 1 | **클립보드 프로** (`modiv.clipboard`) | Paste, Pure Paste / Maccy | 멀티 UTI 핀보드, SQLite FTS5, Vision OCR, ConcealedType 차단 | $30/년 |
| 5 | **파일 선반 · 노치 허브** (`modiv.shelf`) | Dropover, Yoink, Alcove, Bartender / BoringNotch, Ice | 드래그 흔들기 선반, 노치 미디어 HUD, 보안 강화 LAN 공유, 메뉴바 정리 | $48/년 |
| 9 | **윈도우 · 라이브 스위처** (`modiv.window`) | Rectangle Pro / Rectangle, AeroSpace, AltTab, Loop | 가장자리 드래그 스냅(240ms 딜레이·상단 5pt 보호), 17종 단축키, 무-SIP `AXUIElement` | $10/년 |
| 14 | **오토 폴더 · 일괄 리네임** (`modiv.autofolder`) | Hazel, A Better Finder Rename / Transnomino | `DispatchSource` FSEvents, 정규식/날짜 리네임, 100% Undo | $70/년 |
| 15 | **텍스트 확장 · 스니펫 프로** (`modiv.expander`) | TextExpander, Typinator / Espanso | `GlobalEventTapHub`, 동적 매크로, Espanso YAML 호환 | $40/년 |
| 16 | **자연어 스마트 계산 노트** (`modiv.soulver`) | Soulver 3, Calca / Numi | 자연어 수식, 변수, 평수/단위 변환, 오프라인 환율, 날짜 계산 | $35/년 |
| 19 | **자동 타임 트래커** (`modiv.timetrack`) | Timing, Rize / ActivityWatch | 로컬 5초 샘플링, 유휴 절단, 24시간 타임라인, 집중 점수 | $108/년 |
| 21 | **스마트 링크 · 브라우저 라우터** (`modiv.linkrouter`) | OpenIn, Choosy / Velja, Finicky | 도메인/정규식 라우팅, 30종 이상 URL 트래커 자동 세탁 | $22/년 |
| 24 | **선택 텍스트 팝업 액션** (`modiv.popactions`) | PopClip / Easydict | `AXUIElement` 선택 팝업 바, 즉시 계산, URL 세탁, TTS | $24/년 |
| 26 | **대화상자 빠른 폴더 점프** (`modiv.dialogjump`) | Default Folder X / Finder Favorites | 열기/저장 대화상자 감지, `⌘1~⌘9` 즐겨찾기, Finder 점프 | $40/년 |

### 하드웨어 · 오디오 · 입력
| # | 플래그십 스튜디오 | 대체 상용 · 오픈소스 앱 | 핵심 macOS 네이티브 기술 | 연간 절감 |
| ---: | --- | --- | --- | ---: |
| 6 | **디스플레이 DDC 프로** (`modiv.display`) | BetterDisplay Pro / MonitorControl | `IOAVService` 1:1 버스 매칭, 실측 VCP 동기화, RGB/HDR/ICC, 회전, 공장 초기화 | $22/년 |
| 7 | **오디오 믹서 · 에어팟 가드** (`modiv.audio`) | SoundSource, ToothFairy / CoreAudio | macOS 14.2+ 네이티브 `ProcessTap`(커널 확장 0), 10밴드 EQ, BT 마이크 가드 | $56/년 |
| 8 | **배터리 가드 · 전력 프로** (`modiv.power`) | AlDente Pro, Lungo / Amphetamine | 실시간 Power Flow(W), 충전 세일링, 영속 `IOPMAssertion` 잠자기 방지 | $19/년 |
| 11 | **한영 입력 · 마우스 정밀** (`modiv.input`) | BetterMouse / Mos, LinearMouse, Input Source Pro | 앱·URL별 한영 자동 전환, 커서 배지, 관성 스크롤 | $8/년 |
| 13 | **MX 마우스 프로** (`modiv.mxmouse`) | Logi Options+, SteerMouse / logiops | 직접 HID++ 2.0 드라이버, 1:1 DPI/스크롤, MagSpeed, 저속 10x 부스트, 제스처 | $30/년 |

### 미디어 · 발표 · 협업
| # | 플래그십 스튜디오 | 대체 상용 · 오픈소스 앱 | 핵심 macOS 네이티브 기술 | 연간 절감 |
| ---: | --- | --- | --- | ---: |
| 4 | **캡처 · Vision OCR · 최적화** (`modiv.capture`) | CleanShot X, TextSniper, Clop / Shottr, ImageOptim | `ScreenCaptureKit`, 주석, 온디바이스 OCR, 자동 압축 | $61/년 |
| 10 | **캘린더 · 미팅 · 집중** (`modiv.meeting`) | Dato, Session Pro, Endel / MeetingBar, Itsycal | 50종 화상회의 링크, 1분 전 알림, 0 MB 프로시저럴 DSP | $108/년 |
| 17 | **집중 디밍 · 발표 · 키캐스터** (`modiv.presenter`) | HazeOver, Presentify, Keystroke Pro / KeyCastr | 멀티 모니터 디밍, 단축키 HUD, 전체화면 판서, 스포트라이트 | $45/년 |
| 18 | **웹캠 미러 · 눈 휴식 · 타건음** (`modiv.wellness`) | Hand Mirror, LookAway, Klack / Time Out | 0ms 소등 `AVCaptureSession`, 20-20-20 오버레이, 스위치 DSP | $26/년 |
| 22 | **PDF 프로 스튜디오** (`modiv.pdfstudio`) | PDF Squeezer, PDF Expert / PDFgear | `PDFKit` 병합/분할/회전, 72~200 DPI 압축, 워터마크, OCR | $90/년 |
| 23 | **미디어 변환 · 클린 아카이브** (`modiv.mediaconv`) | Permute, BetterZip, Supercharge / Keka, OnyX | `ImageIO`/`AVFoundation` MP4/M4A, 클린 ZIP, 심볼릭 링크·Zip-Slip 차단 | $56/년 |
| 25 | **온디바이스 음성 · 자막** (`modiv.voicenote`) | MacWhisper, Superwhisper / Whisper.cpp | 오프라인 `SFSpeechRecognizer`, 실시간 받아쓰기, SRT/VTT | $96/년 |

### 시스템 · 보안 · 개발자
| # | 플래그십 스튜디오 | 대체 상용 · 오픈소스 앱 | 핵심 macOS 네이티브 기술 | 연간 절감 |
| ---: | --- | --- | --- | ---: |
| 2 | **시스템 모니터 프로** (`modiv.stats`) | iStat Menus 7, TG Pro / Stats, macmon, OverSight | Mach 텔레메트리, P/E 코어, IOReport 전력/온도, 마이크/웹캠 감시 | $22/년 |
| 3 | **Mac 클리너 · 디스크 맵** (`modiv.cleaner`) | CleanMyMac, DaisyDisk / Mole, Pearcleaner, Latest | 60fps 방사형 Sunburst 맵, 백그라운드 에이전트 완전 정리, 휴지통 Sentinel | $50/년 |
| 12 | **로컬 포트 · Docker · Git 허브** (`modiv.devports`) | PortKiller / Sloth, OrbStack, Homebrew Services | `libproc` 포트 조회, Docker/OrbStack UDS, 본인 UID 종료 | $15/년 |
| 20 | **네트워크 · 보안 감사 가드** (`modiv.netguard`) | Little Snitch, WiFi Explorer / LuLu, KnockKnock | 외부 소켓 감시, `SecStaticCode` 시작 프로그램, CoreWLAN | $96/년 |

---

## 아키텍처 · 보안 · 볼트

```mermaid
flowchart LR
    UI["Modiv 허브 UI\n(SwiftUI + AppKit)"] <-->|SQLite WAL + 분산 알림| Core["선택형 코어 엔진\n(Modiv --core-daemon · SMAppService)"]
    UI --> Studios["26종 네이티브 플래그십 스튜디오"]
    Core --> Brokers["저수준 Apple 네이티브 브로커\n(HID++ · IOAVService · ProcessTap · AXUIElement)"]
    Studios --> Brokers
    Studios --> Sandbox["Rust Wasmtime / JS 샌드박스"]
    UI --> Vault[("볼트 저장소\n측정 범위의 삭제 결과")]
    Core --> Vault
```

- **볼트 및 삭제**: 모듈 삭제 시 측정된 잔여 항목과 미완료 작업을 표시합니다. 내보낸 백업과 macOS 관리 기록은 별도로 확인하세요. [복구 안내](docs/RECOVERY.md)
- **코어 엔진 분리 (`Modiv --core-daemon`)**: 설정에서 원클릭으로 켜면 메인 UI 창을 닫아도 지원되는 모듈을 백그라운드에서 실행할 수 있습니다. 클립보드 기록에는 명시적 동의가 필요합니다.
- **투명한 문서 공개**: [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md), [docs/PERMISSIONS.md](docs/PERMISSIONS.md), [docs/DESIGN_SYSTEM.md](docs/DESIGN_SYSTEM.md), [SECURITY.md](SECURITY.md)를 확인하세요.

---

## 설치 및 소스 빌드

### 1. 서명된 공식 DMG 설치 (권장)
[GitHub Releases](https://github.com/ezBuilder/modiv/releases/latest)에서 `Modiv-<version>-arm64.dmg`와 `.sha256` 파일을 내려받아 무결성을 확인한 뒤 `Modiv.app`을 `/Applications`에 넣습니다.

```bash
shasum -a 256 -c Modiv-1.0.2-arm64.dmg.sha256
```

### 2. 소스에서 직접 빌드 및 검증
```bash
# 1. Rust 및 Swift 단위·보안·자동업데이트·린트 테스트
cargo test --manifest-path rust/Cargo.toml
swift test

# 2. 개발 빌드 및 패키지 스모크 검사
bash scripts/build.sh

# 3. Developer ID 서명 릴리스 빌드
bash scripts/build.sh --developer-id "Developer ID Application: 이름 (TEAMID)"
```

---

## 다국어 지원 (10개국어)

macOS 시스템 언어를 자동 감지하며, 타이틀바 또는 설정에서 **10개국어**로 즉시 전환할 수 있습니다:
**한국어** · **English** · **日本語** · **简体中文** · **繁體中文** · **Español** · **Deutsch** · **Français** · **Português (Brasil)** · **Italiano**.

---

## 커뮤니티 · Star 응원 · 신규 모듈 신청

- **GitHub Star로 응원하기**: 우측 상단 **Star** 클릭 한 번이 무료 오픈소스 개발을 지속하는 가장 큰 힘입니다.
- **Mac 사용자에게 공유하기**: [Threads 공유](https://www.threads.net/intent/post?text=%EC%97%B0%EA%B0%84%20%241%2C227%20%EC%83%81%EB%8B%B9%20Mac%20%EC%9C%A0%EB%A3%8C%20%EC%95%B1%2036%EC%A2%85%EC%9D%84%2047MB%20%EB%AC%B4%EB%A3%8C%20%EC%98%A4%ED%94%88%EC%86%8C%EC%8A%A4%20Swift%2BRust%20%EC%95%B1%20%ED%95%98%EB%82%98%EB%A1%9C%20%ED%86%B5%ED%95%A9%ED%95%9C%20Modiv%20https%3A%2F%2Fgithub.com%2FezBuilder%2Fmodiv) &nbsp;&middot;&nbsp; [X 공유](https://twitter.com/intent/tweet?text=Modiv%20-%20%EC%97%B0%EA%B0%84%20%241%2C227%20%EC%83%81%EB%8B%B9%20Mac%20%EC%9C%A0%ED%8B%B8%EB%A6%AC%ED%8B%B0%2036%EC%A2%85%EC%9D%84%20%ED%95%98%EB%82%98%EB%A1%9C%20%ED%86%B5%ED%95%A9%ED%95%9C%20100%25%20%EB%AC%B4%EB%A3%8C%20%EC%98%A4%ED%94%88%EC%86%8C%EC%8A%A4%20macOS%20%ED%94%8C%EB%9E%AB%ED%8F%BC&url=https%3A%2F%2Fgithub.com%2FezBuilder%2Fmodiv)
- **스토어 신규 모듈 신청**: [신규 모듈 신청 폼](https://github.com/ezBuilder/modiv/issues/new?template=module-request.yml) (투표가 많은 모듈부터 네이티브로 개발해 공식 스토어에 추가합니다)
- **모듈 버그 신고**: [버그 신고 폼](https://github.com/ezBuilder/modiv/issues/new?template=bug-report.yml)
- **기여 및 정책**: [CONTRIBUTING.md](CONTRIBUTING.md) · [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md) · [CHANGELOG.md](CHANGELOG.md)
- **개발 후원**: [GitHub Sponsors](https://github.com/sponsors/ezBuilder)
- **보안 · 직접 문의**: `builder.ez+modiv@gmail.com`

---

## Star History

<div align="center">
<a href="https://star-history.com/#ezBuilder/modiv&Date">
 <picture>
   <source media="(prefers-color-scheme: dark)" srcset="https://api.star-history.com/svg?repos=ezBuilder/modiv&type=Date&theme=dark" />
   <source media="(prefers-color-scheme: light)" srcset="https://api.star-history.com/svg?repos=ezBuilder/modiv&type=Date" />
   <img alt="Star History Chart" src="https://api.star-history.com/svg?repos=ezBuilder/modiv&type=Date" width="100%" />
 </picture>
</a>
</div>

---

<div align="center">
  <sub>GNU GPL-3.0 License &middot; Swift · SwiftUI · AppKit · CoreGraphics · IOKit · CoreAudio · Rust로 제작된 무료 오픈소스 macOS 플랫폼</sub>
</div>
