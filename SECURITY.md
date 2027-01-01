# Security Policy

## Supported Versions

Modiv provides active security updates for the latest release on the `main` branch.

| Version | Supported |
| --- | --- |
| `1.0.x` (latest) | Yes |
| `< 1.0.0` | No |

## Reporting a Vulnerability

Please **do not** open a public GitHub issue for security vulnerabilities, privilege escalation, sandbox bypasses, or supply-chain issues.

Report vulnerabilities privately through one of these channels:

1. **GitHub Private Vulnerability Reporting** (preferred once public): `Security -> Advisories -> Report a vulnerability`
2. **Direct Security Email**: `builder.ez+modiv@gmail.com` (subject prefix: `[SECURITY]`)

Include reproduction steps, affected Modiv version, macOS version, and impact assessment. You will receive an acknowledgement within 72 hours.

## Security boundaries in development

- Clipboard history requires opt-in. SQLCipher protects the history database and AES-GCM protects stored images and thumbnails. The login Keychain holds the installation key. Other modules, settings and user exports have separate storage policies.
- App updates, module checks and community feeds have separate automatic network settings. Explicit actions such as cloud AI requests and sharing may transmit data. See [permissions and network access](docs/PERMISSIONS.md).
- The packaged app runs scripts and WebAssembly in a sandboxed service and checks selected operations against module grants. Some native features still use shared macOS permissions. See the [process inventory](docs/PERMISSION-PROCESS-MATRIX.md).
- The installer is disabled while signing and rollback checks remain outstanding. The download digest checks integrity. Publisher authentication requires separate verification.
- Removal receipts report the stores checked. Exports, macOS privacy grants and system-managed containers may remain. See [backup and recovery](docs/RECOVERY.md).
