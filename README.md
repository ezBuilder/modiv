<div align="center">

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/banner-dark.svg" />
  <source media="(prefers-color-scheme: light)" srcset="docs/assets/banner-light.svg" />
  <img src="docs/assets/banner-dark.svg" alt="Modiv — 26 Native macOS Flagship Studios" width="100%" />
</picture>

<br />

**English** &nbsp;|&nbsp; **[한국어](README.ko.md)** &nbsp;|&nbsp; **[日本語](README.ja.md)** &nbsp;|&nbsp; **[简体中文](README.zh-CN.md)**

<br />

[![GitHub Stars](https://img.shields.io/github/stars/ezBuilder/modiv?style=for-the-badge&color=F59E0B&label=Star%20on%20GitHub)](https://github.com/ezBuilder/modiv/stargazers)
[![Latest Release](https://img.shields.io/github/v/release/ezBuilder/modiv?style=for-the-badge&color=2563EB&label=Release)](https://github.com/ezBuilder/modiv/releases/latest)
[![License: GPL v3](https://img.shields.io/badge/License-GPLv3-0EA5E9?style=for-the-badge)](LICENSE)
[![macOS](https://img.shields.io/badge/macOS-14.0%2B_Apple_Silicon_%2F_Intel-0F172A?style=for-the-badge)](https://github.com/ezBuilder/modiv/releases)
[![Swift & Rust](https://img.shields.io/badge/Swift_5.10_+_Rust-1D4ED8?style=for-the-badge)](Package.swift)
[![Languages](https://img.shields.io/badge/i18n-10_Languages-334155?style=for-the-badge)](#internationalization-10-languages)
[![Sponsors](https://img.shields.io/badge/Sponsor-GitHub_Sponsors-DB2777?style=for-the-badge)](https://github.com/sponsors/ezBuilder)

<br />

[Download Latest DMG](https://github.com/ezBuilder/modiv/releases/latest) &nbsp;&middot;&nbsp;
[Star this Repo](https://github.com/ezBuilder/modiv) &nbsp;&middot;&nbsp;
[26 Flagships](#26-native-flagship-studios) &nbsp;&middot;&nbsp;
[Permissions & Privacy](docs/PERMISSIONS.md) &nbsp;&middot;&nbsp;
[Request a Module](https://github.com/ezBuilder/modiv/issues/new?template=module-request.yml) &nbsp;&middot;&nbsp;
[Report a Bug](https://github.com/ezBuilder/modiv/issues/new?template=bug-report.yml)

<br />

> **If Modiv replaced even one paid Mac app or freed up gigabytes of RAM, click `Star` at the top right — it takes 1 second, keeps Modiv 100% free forever under GPL-3.0, and helps more Mac users discover it.**

<br />

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/hero-home-dark.png" />
  <source media="(prefers-color-scheme: light)" srcset="docs/assets/hero-home-light.png" />
  <img src="docs/assets/hero-home-dark.png" alt="Modiv Autonomous Bento Dashboard" width="100%" />
</picture>

</div>

---

## Quick Install (30 Seconds — No Coding Needed)

1. **Download**: Open the **[Latest Releases Page](https://github.com/ezBuilder/modiv/releases/latest)** and click **`Modiv-1.0.2-arm64.dmg`** under **Assets** *(do not download `Source code (zip)` or `.sha256`)*.
2. **Install**: Double-click the downloaded `.dmg` file and drag **Modiv** into your **Applications** folder.
3. **Launch**: Open **Modiv** from Applications and grant the permissions you need. Automatic app installation is currently disabled pending signed update and recovery verification. See [update recovery](docs/RECOVERY.md).

> **macOS First-Launch Note**: Check the signature of the release you install. Development builds may be ad hoc signed. See [permissions](docs/PERMISSIONS.md).

---

## Why Modiv?

Most macOS power users install **10 to 20 separate resident utilities and background daemons** for clipboard history, drag-to-edge window snapping, external monitor DDC, MX Master mouse control, battery limiting, disk cleanup, and per-app audio mixing. That costs **over $1,227/yr**, wastes gigabytes of memory, and scatters leftover `.plist` debris across `~/Library`.

**Modiv** replaces **36 commercial and open-source utilities** inside a single, auditable, 100% free **Swift + Rust** native app.

<div align="center">
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/benchmark-dark.svg" />
  <source media="(prefers-color-scheme: light)" srcset="docs/assets/benchmark-light.svg" />
  <img src="docs/assets/benchmark-dark.svg" alt="Memory Footprint Benchmark — Modiv vs Standalone Utilities" width="100%" />
</picture>
</div>

<br />

| Metric | 20–36 Standalone Utilities | **Modiv** |
| --- | ---: | ---: |
| **Background Daemons** | 12–20+ (Logi Options+ alone: 829 MB) | **1 optional Core Engine** (UI can close safely) |
| **Measured Memory (`phys_footprint`)** | 1.5 GB – 3.0 GB+ | **~47 MB** |
| **Uninstall Residue** | Scattered `~/Library/Preferences` & caches | **Measured removal receipt** ([recovery](docs/RECOVERY.md)) |
| **Network & Privacy** | Forced accounts & telemetry | **App, module and community checks require consent** |
| **Annual Software Cost** | **$1,227 / yr** | **$0 Forever (GNU GPL-3.0)** |
| **Updates & Integrity** | Fragmented background updaters | **Manual release checks · installation disabled** |

---

## Official Curated Store & 1-Click Starter Packs

Install only the studios you need in one click, or pick a curated starter pack (**Mac Essentials**, **Developer Pro**, **Hardware & Desk Setup**, **Creator & Focus**). Removal reports measured remaining items and any incomplete cleanup. See [backup and recovery](docs/RECOVERY.md).

- **App updates** can be checked manually. Automatic installation remains disabled pending signing and recovery verification.
- **Paginated Announcements & Changelog Board**: Built-in 2-pane bulletin board with category filters, search, and long-form release notes right from the titlebar.
- **1-Click Feedback & New Module Requests**: Report module bugs (with auto-filled macOS/chip/module metadata) or request new official store modules directly from Modiv.

<div align="center">
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/store-26-dark.png" />
  <source media="(prefers-color-scheme: light)" srcset="docs/assets/store-26-light.png" />
  <img src="docs/assets/store-26-dark.png" alt="Modiv Official 26 Flagship Store" width="100%" />
</picture>
</div>

Screenshots show the interface and do not establish independent security verification.

---

## Flagship Spotlights

<table>
  <tr>
    <td width="50%">
      <img src="docs/assets/studio-mxmouse.png" alt="MX Mouse Pro Studio" width="100%" />
      <p align="center"><strong>#13 MX Mouse Pro (HID++ 2.0)</strong><br />Direct MX Master 3/3S hardware DPI, MagSpeed SmartShift sync, 10x low-speed scroll boost, and 5-way thumb gestures without Logi Options+ bloat</p>
    </td>
    <td width="50%">
      <img src="docs/assets/studio-display.png" alt="Display DDC Pro Studio" width="100%" />
      <p align="center"><strong>#6 Display DDC Pro (Apple Silicon IOAVService)</strong><br />1:1 monitor bus matching, true VCP brightness/contrast/volume sync, RGB gain, ColorSync ICC, HDR toggle, rotation, mirroring, and monitor factory reset</p>
    </td>
  </tr>
  <tr>
    <td width="50%">
      <img src="docs/assets/studio-clipboard.png" alt="Clipboard Pro Studio" width="100%" />
      <p align="center"><strong>#1 Clipboard Pro (SQLite FTS5 & Vision OCR)</strong><br />Multi-UTI pinboards, sub-millisecond FTS5 search, Pure Paste, UTM stripper, on-device Vision OCR, and filtering for supported password managers. Clipboard history is off until explicitly enabled.</p>
    </td>
    <td width="50%">
      <img src="docs/assets/studio-stats.png" alt="System Monitor Pro Studio" width="100%" />
      <p align="center"><strong>#2 System Monitor Pro (Apple Silicon Telemetry)</strong><br />Per-core P/E load matrix, real-time IOReport SoC wattage (CPU/GPU/ANE), thermals, network/SSD I/O, and OverSight mic/camera privacy monitoring</p>
    </td>
  </tr>
  <tr>
    <td width="50%">
      <img src="docs/assets/studio-cleaner.png" alt="Deep Cleaner & Sunburst Disk Map" width="100%" />
      <p align="center"><strong>#3 Deep Cleaner & 60fps Sunburst Disk Map</strong><br />Interactive radial storage map, safe symlink-canonicalized cleanup, orphan LaunchAgent/Helper purge, and Trash Sentinel for zero leftover debris</p>
    </td>
    <td width="50%">
      <img src="docs/assets/announcements-board.png" alt="Announcements & Changelog Board" width="100%" />
      <p align="center"><strong>Paginated Announcements & Changelog Board</strong><br />Dedicated 2-pane release board with search, category filters, numbered pagination, and structured full-length changelogs inside the app</p>
    </td>
  </tr>
</table>

---

## 26 Native Flagship Studios

### Productivity & Workflow
| # | Flagship Studio | Replaces (Commercial / OSS) | Core Native Tech | Est. Savings |
| ---: | --- | --- | --- | ---: |
| 1 | **Clipboard Pro** (`modiv.clipboard`) | Paste, Pure Paste / Maccy | Multi-UTI Pinboard, SQLite FTS5, Vision OCR, ConcealedType Guard | $30/yr |
| 5 | **Notch & File Shelf** (`modiv.shelf`) | Dropover, Yoink, Alcove, Bartender / BoringNotch, Ice | Shake-to-Stash Shelf, Notch Media HUD, Hardened LAN Share, MenuBar | $48/yr |
| 9 | **Window Studio** (`modiv.window`) | Rectangle Pro / Rectangle, AeroSpace, AltTab, Loop | Drag-to-Edge Snap (240ms Dwell Delay & 5pt Top Guard), 17 Shortcuts, Live Switcher | $10/yr |
| 14 | **Auto Folder & Rename** (`modiv.autofolder`) | Hazel, A Better Finder Rename / Transnomino | `DispatchSource` FSEvents, Regex/Date Batch Rename, 100% Undo | $70/yr |
| 15 | **Text Expander Pro** (`modiv.expander`) | TextExpander, Typinator / Espanso | `GlobalEventTapHub`, Dynamic Macros, Espanso YAML Import | $40/yr |
| 16 | **Smart Calc Note** (`modiv.soulver`) | Soulver 3, Calca / Numi | Natural-Language Math, Variables, Units, Offline FX, Date Math | $35/yr |
| 19 | **Time Tracker** (`modiv.timetrack`) | Timing, Rize / ActivityWatch | Local 5s Sampler, Idle Cutoff, 24h Timeline, Focus Score | $108/yr |
| 21 | **Smart Link Router** (`modiv.linkrouter`) | OpenIn, Choosy / Velja, Finicky | Domain/Regex Browser Routing, 30+ Tracking Param Cleaner | $22/yr |
| 24 | **Pop Actions** (`modiv.popactions`) | PopClip / Easydict | `AXUIElement` Selection Bar, Instant Calc, Clean URL, TTS | $24/yr |
| 26 | **Dialog Quick Jump** (`modiv.dialogjump`) | Default Folder X / Finder Favorites | Open/Save Dialog Detection, `⌘1-⌘9` Favorites, Finder Jump | $40/yr |

### Hardware, Audio & Input
| # | Flagship Studio | Replaces (Commercial / OSS) | Core Native Tech | Est. Savings |
| ---: | --- | --- | --- | ---: |
| 6 | **Display DDC Pro** (`modiv.display`) | BetterDisplay Pro / MonitorControl | 1:1 `IOAVService` Bus Match, True VCP Sync, RGB/HDR/ICC, Rotation, Factory Reset | $22/yr |
| 7 | **Audio Mixer Pro** (`modiv.audio`) | SoundSource, ToothFairy / CoreAudio | macOS 14.2+ Native `ProcessTap` (No Kext), 10-Band EQ, BT Mic Guard | $56/yr |
| 8 | **Battery Guard** (`modiv.power`) | AlDente Pro, Lungo / Amphetamine | Live Power Flow (W), Charge Sailing, Persistent `IOPMAssertion` Keep-Awake | $19/yr |
| 11 | **Input & Pointer Pro** (`modiv.input`) | BetterMouse / Mos, LinearMouse, Input Source Pro | Per-App/URL IME Switch, Caret HUD, Inertia Scroll | $8/yr |
| 13 | **MX Mouse Pro** (`modiv.mxmouse`) | Logi Options+, SteerMouse / logiops | Direct HID++ 2.0 Driver, 1:1 DPI/Scroll, MagSpeed, 10x Low-Speed Boost, Gestures | $30/yr |

### Media, Creator & Collaboration
| # | Flagship Studio | Replaces (Commercial / OSS) | Core Native Tech | Est. Savings |
| ---: | --- | --- | --- | ---: |
| 4 | **Capture & Vision OCR** (`modiv.capture`) | CleanShot X, TextSniper, Clop / Shottr, ImageOptim | `ScreenCaptureKit`, Annotations, On-Device OCR, Auto-Compress | $61/yr |
| 10 | **Calendar & Focus** (`modiv.meeting`) | Dato, Session Pro, Endel / MeetingBar, Itsycal | 50+ Meeting Links, 1-Min Alert, 0 MB Procedural DSP Audio | $108/yr |
| 17 | **Presenter Studio** (`modiv.presenter`) | HazeOver, Presentify, Keystroke Pro / KeyCastr | Multi-Display Dim, Keycast HUD, Live Draw, Spotlight | $45/yr |
| 18 | **Wellness Studio** (`modiv.wellness`) | Hand Mirror, LookAway, Klack / Time Out | 0ms-Off `AVCaptureSession`, 20-20-20 Overlay, Mechanical Switch DSP | $26/yr |
| 22 | **PDF Studio Pro** (`modiv.pdfstudio`) | PDF Squeezer, PDF Expert / PDFgear | `PDFKit` Merge/Split/Rotate, 72–200 DPI Squeeze, Watermark, OCR | $90/yr |
| 23 | **Media & Clean Archive** (`modiv.mediaconv`) | Permute, BetterZip, Supercharge / Keka, OnyX | `ImageIO`/`AVFoundation` MP4/M4A, Clean ZIP, Symlink & Zip-Slip Guard | $56/yr |
| 25 | **VoiceNote & Subtitles** (`modiv.voicenote`) | MacWhisper, Superwhisper / Whisper.cpp | Offline `SFSpeechRecognizer`, Live Dictation, SRT/VTT Export | $96/yr |

### System, Security & Developer
| # | Flagship Studio | Replaces (Commercial / OSS) | Core Native Tech | Est. Savings |
| ---: | --- | --- | --- | ---: |
| 2 | **Stats Pro** (`modiv.stats`) | iStat Menus 7, TG Pro / Stats, macmon, OverSight | Mach Telemetry, P/E Cores, IOReport Power/Thermals, Mic/Cam Privacy | $22/yr |
| 3 | **Deep Cleaner & Disk Map** (`modiv.cleaner`) | CleanMyMac, DaisyDisk / Mole, Pearcleaner, Latest | 60fps Radial Sunburst Map, LaunchAgent/Helper Deep Purge, Trash Sentinel | $50/yr |
| 12 | **DevOps Local Hub** (`modiv.devports`) | PortKiller / Sloth, OrbStack, Homebrew Services | `libproc` Port Inspector, Docker/OrbStack UDS, Own-UID Kill | $15/yr |
| 20 | **NetGuard Pro** (`modiv.netguard`) | Little Snitch, WiFi Explorer / LuLu, KnockKnock | Outbound Socket Audit, `SecStaticCode` Startup Check, CoreWLAN | $96/yr |

---

## Architecture, Security & Vault

```mermaid
flowchart LR
    UI["Modiv Hub UI\n(SwiftUI + AppKit)"] <-->|SQLite WAL + Notifications| Core["Optional Core Engine\n(Modiv --core-daemon · SMAppService)"]
    UI --> Studios["26 Native Flagship Studios"]
    Core --> Brokers["Low-Level Apple Brokers\n(HID++ · IOAVService · ProcessTap · AXUIElement)"]
    Studios --> Brokers
    Studios --> Sandbox["Rust Wasmtime / JS Sandbox"]
    UI --> Vault[("Vault storage\nMeasured removal receipt")]
    Core --> Vault
```

- **Vault and removal** reports cover the scope measured and any incomplete work. Exports and macOS-managed records require separate review. See [recovery](docs/RECOVERY.md).
- **Separated Core Engine (`Modiv --core-daemon`)**: Close the main Hub window completely while supported background modules can continue running. Clipboard history requires explicit consent.
- **Full Transparency**: Read [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md), [docs/PERMISSIONS.md](docs/PERMISSIONS.md), [docs/DESIGN_SYSTEM.md](docs/DESIGN_SYSTEM.md), and [SECURITY.md](SECURITY.md).

---

## Install & Build from Source

### 1. Download Signed Release (Recommended)
Download `Modiv-<version>-arm64.dmg` and its `.sha256` checksum from [GitHub Releases](https://github.com/ezBuilder/modiv/releases/latest), verify integrity, and drag **Modiv.app** into `/Applications`:

```bash
shasum -a 256 -c Modiv-1.0.2-arm64.dmg.sha256
```

### 2. Build from Source
**Prerequisites**: macOS 14.0+ (Apple Silicon / Intel), Xcode 16+ / Swift 5.10+, Rust toolchain (`rustup target add wasm32-unknown-unknown`).

```bash
# 1. Run Rust & Swift test suites (includes Security, Auto-Update E2E & DesignLint)
cargo test --manifest-path rust/Cargo.toml
swift test

# 2. Build a development bundle and run the packaged smoke check
bash scripts/build.sh

# 3. Build Developer ID signed release bundle
bash scripts/build.sh --developer-id "Developer ID Application: Your Name (TEAMID)"
```

---

## Internationalization (10 Languages)

Modiv detects macOS system language automatically and supports instant live switching across **10 languages** from the titlebar or Settings:
**한국어 (Korean)** · **English** · **日本語 (Japanese)** · **简体中文 (Simplified Chinese)** · **繁體中文 (Traditional Chinese)** · **Español (Spanish)** · **Deutsch (German)** · **Français (French)** · **Português (Brazilian Portuguese)** · **Italiano (Italian)**.

---

## Community, Requests & Support

- **Star Modiv on GitHub**: Click **Star** in the top-right corner — the fastest free way to support development and help Mac users discover Modiv.
- **Share with Mac Users**: [Share on X](https://twitter.com/intent/tweet?text=Modiv%20replaces%20%241%2C227%2Fyr%20of%20paid%20macOS%20utilities%20(Logi%20Options%2B%2C%20BetterDisplay%2C%20Rectangle%2C%20CleanShot%2C%20CleanMyMac)%20in%20one%2047MB%20free%20open-source%20Swift%2BRust%20app.&url=https%3A%2F%2Fgithub.com%2FezBuilder%2Fmodiv) &nbsp;&middot;&nbsp; [Share on Threads](https://www.threads.net/intent/post?text=Modiv%20replaces%20%241%2C227%2Fyr%20of%20paid%20macOS%20utilities%20in%20one%2047MB%20free%20open-source%20app%20https%3A%2F%2Fgithub.com%2FezBuilder%2Fmodiv) &nbsp;&middot;&nbsp; [Submit on Hacker News](https://news.ycombinator.com/submitlink?u=https%3A%2F%2Fgithub.com%2FezBuilder%2Fmodiv&t=Modiv%20%E2%80%93%20100%25%20free%20open-source%20Swift%2BRust%20macOS%20platform%20replacing%2036%20utilities%20in%2047MB)
- **Request a New Store Module**: [Open a Module Request](https://github.com/ezBuilder/modiv/issues/new?template=module-request.yml) (top-voted requests are prioritized for native development)
- **Report a Module Bug**: [Open a Bug Report](https://github.com/ezBuilder/modiv/issues/new?template=bug-report.yml)
- **Contribute**: Read [CONTRIBUTING.md](CONTRIBUTING.md), [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md), and [CHANGELOG.md](CHANGELOG.md)
- **Sponsor Development**: [GitHub Sponsors](https://github.com/sponsors/ezBuilder)
- **Security / Direct Contact**: `builder.ez+modiv@gmail.com`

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
  <sub>GNU GPL-3.0 License &middot; Built natively for macOS with Swift, SwiftUI, AppKit, CoreGraphics, IOKit, CoreAudio, and Rust.</sub>
</div>
