# macOS permissions and network access

macOS grants access at a process or application boundary. The host and its optional daemon share native broker code. A grant may benefit multiple modules. The [module inventory](PERMISSION-PROCESS-MATRIX.md) lists representative call sites. Review grants under System Settings > Privacy & Security.

## Permission Matrix

| Permission | Category | Modules That Use It | Exact Local Purpose |
| --- | --- | --- | --- |
| **Accessibility** | Core Control | Window Studio, Pop Actions, Dialog Quick Jump, Input Pro | Read/move/resize active windows (`AXUIElement`), detect Open/Save dialogs, read selected text for Pop Actions |
| **Input Monitoring** | Core Control | MX Mouse Pro, Window Studio, Text Expander, Presenter | Observe global shortcuts, mouse thumb gestures, low-speed wheel smoothing, and text snippet triggers locally |
| **Screen Recording** | Core Control | Capture & Vision OCR, Window Switcher | Capture user-initiated regions/windows (`ScreenCaptureKit`) and render live window thumbnails |
| **System Audio Capture** | Media & Audio | Audio Mixer Pro | Per-app volume control and 10-band EQ using native macOS 14.2+ `CoreAudio ProcessTap` (zero kernel extensions) |
| **Calendar (Full Access)** | Productivity | Calendar & Focus | Display upcoming local events, 1-minute meeting alerts, and one-click meeting links |
| **Camera** | Media & Wellness | Wellness Studio (Hand Mirror) | Preview a camera image inside the popover |
| **Microphone** | Media & Voice | VoiceNote & Subtitles | Local speech capture for on-device dictation |
| **Speech Recognition** | Media & Voice | VoiceNote & Subtitles | Offline `SFSpeechRecognizer` transcription and SRT/VTT subtitle export |
| **Full Disk Access** | System Maintenance | Deep Cleaner & Disk Map | Scan large developer caches, orphaned `LaunchAgents`, and system storage maps when explicitly triggered |

## Hardware & Display Permissions

- **Display DDC Pro** communicates directly over Apple Silicon `IOAVService` / I2C and standard `CoreGraphics` / `ColorSync` APIs — no kernel extension or network access is required.
- **MX Mouse Pro** communicates directly with Logitech HID++ 2.0 receivers/Bluetooth devices via `IOHIDManager` — no Logitech cloud account, web helper, or telemetry daemon is installed.

## Network choices

Automatic app and module checks and community refresh start disabled. A manual check can contact GitHub or a selected registry once. GitHub receives normal HTTP metadata, including the IP address and user agent, for requests to its API and raw content service. Announcements also ship with the app. A registry receives module lookup and download requests.

Cloud AI providers can receive prompts and API credentials. A CLI provider may contact its own service. Localhost requests go to a service on the same Mac. LAN discovery and sharing can expose device information and selected files to peers. Search providers receive query text. Review the destination and content before invoking these features. No complete transport audit or packet capture has established an offline guarantee for the app.

Clipboard exclusions use pasteboard markers and a frontmost-app hint. A copy can originate in another app. Avoid automatic history for sensitive workflows. VoiceNote requires local recognition support before submitting audio.

## Revocation

Pause a module and disable automatic features separately. Revoke macOS grants in System Settings. Removal does not automatically reset macOS privacy records. See [recovery instructions](RECOVERY.md).
