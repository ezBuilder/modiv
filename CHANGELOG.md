# Changelog

All notable changes to **Modiv** are documented in this file.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

---

## [Unreleased] (`develop`)

### Changed
- Clipboard history and automatic app, module and community checks require opt-in. VoiceNote requires on-device recognition.
- Enabling history converts existing clipboard data to encrypted storage. [Back up before upgrading](docs/RECOVERY.md).
- Module removal supports encrypted backups, interrupted cleanup recovery and a receipt with measured results.
- Selected operations require per-module grants. The packaged app runs scripts and WebAssembly in a sandboxed service.
- Automatic app installation is disabled pending verification of signing and rollback. Manual release checks remain available.

---

## [1.0.2] - 2026-12-30

### Fixed
- **Dashboard showed "On Battery" while on external power** (#3): a Mac connected to a dock or charger but not actively charging (full or charge-limited) was labeled as running on battery. The dashboard power widget now distinguishes charging, on AC power without charging, and on battery.

### Added
- **Brazilian Portuguese (`pt-BR`) Localization**: Added full UI strings, metadata and store taglines for all 26 flagship modules, dashboard widget and preset titles, and automatic system language detection, as a new display language (#4, thanks @BirdRa1n).
- **Italian (`it`) Localization**: Added UI strings, metadata and store taglines for all 26 flagship modules, dashboard widget and preset titles, AI Studio inspiration prompts, and automatic system language detection, bringing Modiv to 10 display languages (#1, thanks @m33ch).

### Changed
- The Italian Wellness Studio category now matches the other languages (Collaboration), and long sidebar and update-card titles shrink to fit instead of truncating.

---

## [1.0.1] - 2026-12-27

### Added
- **MX Mouse Pro Explicit HID++ 2.0 Release Undivert**: Added `HIDPP20Codec.buildHardwareReleasePackets` and `LogitechHIDPPBroker.releaseHardwareDiversionsBeforeClose` so tearing down or uninstalling `modiv.mxmouse` automatically sends explicit undivert packets for all 4 managed buttons (`0x00C3`, `0x00C4`, `0x005B`, `0x005D`), thumb wheel, and HiRes wheel right before closing the `IOHIDManager` channel (with optional factory SmartShift/1000 DPI restore), returning the mouse to default hardware behavior immediately without toggling its power switch.
- **Beginner 3-Step Quick Install Guide**: Added direct DMG download instructions and Gatekeeper guidance at the top of all 4 READMEs (`EN`, `KO`, `JA`, `ZH-CN`).

---

## [1.0.0] - 2026-12-27

### Added
- **26 Native macOS Flagship Studios** (100% free & open source under **GNU GPL-3.0**):
  - *Productivity & Workflow*: Clipboard Pro, Notch & File Shelf, Window Studio (with configurable `240 ms` drag-to-edge dwell delay, `5 pt` top-edge protection, optional top-edge maximize toggle, and mid-drag `Esc` cancel), Auto Folder & Rename, Text Expander Pro, Smart Calc Note, Time Tracker, Smart Link Router, Pop Actions, Dialog Quick Jump.
  - *Hardware, Audio & Input*: Display DDC Pro (Apple Silicon `IOAVService` 1:1 matching, true VCP read sync, **Power/Wake DDC Brightness & Picture Auto-Restore Engine with 12s hardware-reset watchdog**, RGB/ColorSync/HDR, rotation, mirroring, factory reset), Audio Mixer Pro (native `ProcessTap`, 10-band EQ), Battery Guard (Charge Sailing & persistent Keep-Awake), Input & Pointer Pro, MX Mouse Pro (direct HID++ 2.0, 1:1 DPI/MagSpeed SmartShift, 10x low-speed scroll boost, 5-way thumb gestures).
  - *Media, Creator & Collaboration*: Capture & Vision OCR, Calendar & Focus (0 MB procedural DSP soundscapes), Presenter Studio, Wellness Studio, PDF Studio Pro, Media & Clean Archive, VoiceNote & Subtitles.
  - *System, Security & Developer*: Stats Pro (Apple Silicon P/E cores, IOReport power, OverSight privacy guard), Deep Cleaner & Disk Map (60fps radial sunburst, LaunchAgent/Helper purge), DevOps Local Hub, NetGuard Pro.
- **Separated Core Engine (`Modiv --core-daemon`)**: Optional `SMAppService` background daemon keeps Window Snap, MX Mouse, Display DDC Auto-Restore, Keep-Awake, and Clipboard running seamlessly even when the Hub window is closed.
- **Zero-Residue 0-Byte Vault**: Single opaque SQLite WAL Vault with verified 0-Byte 6-stage module uninstall and full self-uninstaller.
- **Atomic App & Module Auto-Updater**: GitHub Releases detection over HTTPS, mandatory `.sha256` verification, strict `codesign` + Developer ID Team ID validation, downgrade blocking, atomic `.app` replacement, and automatic stale Core Daemon cycling.
- **Curated Store, Paginated Announcements Board & 8-Language Localization**: 4 one-click starter packs, 2-pane paginated changelog board (24 entries), 50/50 `[Settings] | [Support]` sidebar footer, and instant live switching across Korean, English, Japanese, Simplified Chinese, Traditional Chinese, Spanish, German, and French.
- **Open-Source Community Standards**: Added `SECURITY.md`, `CODE_OF_CONDUCT.md`, `CHANGELOG.md`, `docs/ARCHITECTURE.md`, `docs/PERMISSIONS.md`, `.github/PULL_REQUEST_TEMPLATE.md`, and adaptive dark/light showcase graphics.

### Fixed
- **Display DDC Pro Monitor-Switch Stability**: Locked header sync badge height (`24 pt`), metadata bar height (`26 pt`), and Main Display toggle chip height (`28 pt`) with generation-guarded async DDC probing to eliminate vertical layout jumps when switching displays.

### Security
- **Deep Cleaner Path Canonicalization**: Added symlink resolution, control-character rejection (`\n`, `\r`, `\0`), safe `/bin/mv -f --` delimiters, and unique trash suffixes.
- **Fail-Closed Self-Updater**: Enforced HTTPS-only URLs, filename sanitization, mandatory `.sha256` verification, strict `codesign` + Team ID check, and downgrade blocking.
- **Clean Archive Zip-Slip & Symlink Defense**: Blocked symlink ZIP entries (`unzip -Z`) and backslash/null-byte traversal paths before extraction.
- **Notch LAN Shelf Hardening**: Upgraded share tokens to 24 characters with constant-time validation, strict CSP, `nosniff`, `no-store`, header sanitization, HTML attribute escaping, and a 256 MB transfer limit.
- **Marketplace Worker Auth & Namespace Protection**: Enforced `REGISTRY_PUBLISH_TOKEN` bearer authentication (fail-closed `503`/`401`), reserved `modiv.*` namespace protection, and a 512 KB package limit.
- **Vault, Sandbox & Module Upgrade Guards**: Hardened Keychain accessibility (`WhenUnlockedThisDeviceOnly`), extended SSRF blocking to obfuscated/IPv6-mapped/CGNAT addresses, and prevented silent capability escalation or version downgrades during remote module updates.
