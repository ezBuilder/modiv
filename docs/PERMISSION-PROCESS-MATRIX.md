# Permission and process inventory

The development package contains six separately ad-hoc signed XPC services. The packaged smoke verified distinct process IDs, closed connections, a synthetic broker callback and a denied request. These checks do not establish which macOS permission prompts a user will see. The app and optional daemon still share native code and app-level Apple Events, JIT, microphone, camera and calendar entitlements.

| Process | Selected work | Trust and remaining exposure |
| --- | --- | --- |
| GUI and core daemon | Lifecycle, grant storage and clipboard ownership | Shared access remains for direct studio calls, automation, hardware and clipboard operations. The GUI is unsandboxed. |
| Input service | Input source selection and natural scroll commands | App-private service. Keyboard hooks and accessibility paths remain elsewhere. |
| Audio service | Device selection, volume, mute and snapshot commands | Direct process taps and other audio paths remain. |
| Capture service | Broker OCR, compression and color commands | Studio capture and other clipboard paths remain direct. |
| Cleaner service | Cache classes and scanning commands | The helper enumerates eligible caches. It rejects caller-supplied paths on this route. |
| Network service | Connection inventory and status | Update, community, sharing and other clients run separately from this service. |
| Runtime service | Packaged JavaScriptCore and WASM, including synthetic reverse broker requests | App Sandbox. No separate per-module OS identity. Command checks and host-side grants still matter. |
| ModivUpdater | Gated distribution signing checks, journal, exchange and health protocol | Packaged but installation disabled. No trusted installation tested. |

Packaged clients check the service identifier and code directory hash. The five native services check the host hash too. The sandboxed runtime checks the host identifier. Distribution adds Developer ID and matching team requirements. An ad-hoc identifier alone cannot authenticate a publisher. Only the runtime has the sandbox entitlement. The native helpers share an executable and use different service identities and command sets. Their process separation does not constrain all OS access.

Host grants start empty and are limited by the module manifest and command policy. Settings can change operation grants. Sessions are invalidated on revocation and refreshed during synchronization. BrokerSessionTests exercises the 26 native manifests with a stub dispatcher. BrokerRoutingGuardrailTests checks selected UI method names. It cannot detect every indirect call.

## Catalog inventory

The rows give declared capabilities without the cap prefix. They describe representative broker dependencies, including ones reached via services. They are not a measured list of effective privileges.

| Module / studio | Declared capabilities | Representative dependency |
| --- | --- | --- |
| clipboard / Clipboard | clipboard.readwrite, hotkey.global, vision.ocr | `ClipboardProBroker` monitor, capture and paste |
| stats / Stats | telemetry.read, process.signal_own, audio.device | `StatsViewModel` uses `MachTelemetryBroker` and `HardwarePrivacyMonitor` |
| cleaner / Cleaner | fs.library_audit | `CleanerAuditBroker` scanning and cleanup |
| capture / Capture | screen.capture, vision.ocr, media.transcode, screen.colorpick, clipboard.readwrite | `VisionCaptureBroker`, `MediaOptimizerBroker` |
| shelf / Shelf | pointer.gesture, notch.surface, media.nowplaying, menubar.manage, net.lan_discovery | `NotchShelfBroker`, `MenuBarManagerBroker` |
| display / Display | display.ddc, display.virtual, input.eventtap | `DisplayBroker`, `DisplayBrightnessRestoreEngine` |
| audio / Audio | audio.processtap, audio.device, bluetooth.connect | `AudioBroker`, `AudioProcessTapEngine` |
| power / Power | power.assertion, power.smc, telemetry.read | `PowerViewModel` uses `PowerBroker` |
| window / Window | window.accessibility, hotkey.global, screen.overlay, input.eventtap | `WindowBroker`, `WindowSwitcherEngine` |
| meeting / Meeting | calendar.read, scheduler.cron, audio.device | `CalendarFocusBroker`, `SoundscapeEngine` |
| input / Input | input.eventtap, input.imeswitch, pointer.gesture, screen.overlay | `InputSourceBroker`, `PointerInertiaEngine` |
| devports / DevOps | process.port_inspect, process.signal_own, cli.status_probe | `DevOpsBroker`, `ClipboardProBroker` |
| mxmouse / MXMouse | input.eventtap, pointer.gesture, hotkey.global, telemetry.read | `LogitechHIDPPBroker`, `MXPointerScrollEngine` |
| autofolder / AutoFolder | fs.library_audit | `AutoFolderBroker` |
| expander / Expander | input.eventtap, clipboard.readwrite | `TextExpanderBroker`, `ClipboardProBroker` |
| soulver / Soulver | clipboard.readwrite | `SmartMathEngine`, `ClipboardProBroker` |
| presenter / Presenter | screen.overlay, input.eventtap | `PresenterOverlayBroker` |
| wellness / Wellness | camera.ephemeral_preview, audio.device, input.eventtap | `WellnessStudioBroker` |
| timetrack / TimeTrack | telemetry.read, scheduler.cron | `TimeTrackerBroker`, `ClipboardProBroker` |
| netguard / NetGuard | process.port_inspect, fs.library_audit, telemetry.read | `NetGuardBroker` |
| linkrouter / LinkRouter | url.handler, clipboard.readwrite | `LinkRouterBroker`, `ClipboardProBroker` |
| pdfstudio / PDFStudio | media.transcode | `PDFStudioBroker`, `ClipboardProBroker` |
| mediaconv / MediaConv | media.transcode, fs.library_audit | `MediaArchiveBroker` |
| popactions / PopActions | window.accessibility, input.eventtap, clipboard.readwrite | `PopActionsBroker` |
| voicenote / VoiceNote | audio.device, media.transcode | `VoiceNoteBroker`, `ClipboardProBroker` |
| dialogjump / DialogJump | window.accessibility, fs.library_audit | `DialogJumpBroker` |

Direct callers remain in studios, HomeView, CommandPalette, SystemBroker, Diagnostics and PluginHost. Script effects such as clipboard writes and system toggles check grants but still use host callbacks. Unpackaged test hosts use in-process runtimes. Packaged OS attribution, failure during an operation, per-module denial on real adapters and comparative resource use still need testing.
