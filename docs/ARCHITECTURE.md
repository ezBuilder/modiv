# Modiv Architecture

The SwiftUI and AppKit host registers 26 native modules. The optional Core Engine runs the same executable under a separate process ID. Both use shared broker code. See the [process inventory](PERMISSION-PROCESS-MATRIX.md) for the access this implies.

## System Topology

```mermaid
flowchart LR
    UI["Modiv Hub UI\n(SwiftUI + AppKit)"] <-->|Vault WAL + Distributed Notifications| Core["Optional Core Engine\n(Modiv --core-daemon · SMAppService)"]
    UI --> Router["Flagship Studio Router\n(26 Native Studios)"]
    Core --> Brokers["Low-Level Native Brokers"]
    Router --> Brokers
    Brokers --> HID["HID++ 2.0 (IOHIDManager)\nMX Mouse Pro"]
    Brokers --> DDC["IOAVService & ColorSync\nDisplay DDC Pro"]
    Brokers --> Audio["CoreAudio ProcessTap\nAudio Mixer Pro"]
    Brokers --> Input["GlobalEventTapHub & AXUIElement\nWindow · Input · Expander"]
    Router --> Grants["Operation grants and module sessions"]
    Grants --> Services["Input, audio, capture, cleaner and network XPC services"]
    Router -->|Packaged runtime XPC| Sandbox["Rust wasmi / JS Sandbox\n(Community Modules)"]
    UI --> Vault[("Modiv vault\nSQLite WAL + FTS5 + Scoped Plugins")]
    Core --> Vault
```

## State and activation

The host resolves stored state before activating installed modules. Missing or malformed state is treated as restricted on restore. Clipboard history also requires a separate consent record. The broker acquires an exclusive file lock before starting a monitor and records the initial change counter. Each poll checks committed consent and state under a second lock shared with policy writes. Stale timer generations are discarded. Distributed notifications prompt the daemon to reload. Notifications do not authenticate a sender or guarantee an acknowledged handoff.

## Data and recovery

The settings database, module directories and encrypted clipboard database have distinct roles. The clipboard key and module credentials live in per-module Keychain services. A purge stages module files and records settings before deleting credentials. See [storage and recovery](RECOVERY.md) for the boundaries and failure modes.

## Extensions and updates

Rust wasmi enforces WASM resource limits. The JavaScript bridge checks individual commands against manifest capabilities. Packaged scripts and WASM run in the sandboxed runtime service. Script broker requests return to the host over a callback bound to its session. The host checks grants before dispatching supported operations. Direct native calls still share OS access. Marketplace declarations cannot establish independent safety evidence. Download selection and checksums are separate from publisher authentication. Self-installation stays disabled pending signed acceptance and rollback compatibility checks.
