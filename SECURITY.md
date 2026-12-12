# Security Policy

## Supported Versions

Security fixes are backported to the latest minor release line only:

| Version | Supported |
| --- | :---: |
| `0.4.x` | ✅ |
| `< 0.4.0` | ❌ |

## Reporting a Vulnerability

**Please do not report security vulnerabilities through public GitHub issues.**

Report security issues privately via **GitHub Security Advisories**:
https://github.com/vaaandark/det/security/advisories/new

Include as much of the following as possible:
- Affected version(s) and platform(s) (Android, Linux, Windows, Web)
- Component (E2EE / Olm / Megolm, authentication / OIDC / SSO, URL preview / SSRF, updater, local storage, etc.)
- Minimal reproduction steps or proof of concept
- Expected impact

We aim to acknowledge reports within **72 hours** and coordinate disclosure once a fix is released.

## Security Architecture Summary

- **End-to-End Encryption**: Powered by Rust [`vodozemac`](https://github.com/matrix-org/vodozemac) via `flutter_vodozemac` (native FFI on Android/Linux/Windows, WASM on Web), supporting Olm, Megolm, SSSS secret storage, cross-signing, SAS emoji/number & QR verification, encrypted Megolm key import/export, and MSC3814 dehydrated devices.
- **Multi-Account Isolation**: Each account uses an isolated SQLite / IndexedDB store (`det_<accountId>`); switching accounts or logging out clears in-memory caches, pending attachments, URL previews, notifications, and shortcuts.
- **URL Preview SSRF Protection**: Client-side OpenGraph fallback validates URL schemes (`http`/`https` only), resolves host DNS before connecting, blocks loopback, private RFC1918, CGNAT, link-local, and `.local`/`.internal` hosts, and caps downloaded bytes.
- **Verified In-App Updates**: Release downloads are verified against `SHA256SUMS` before Android APK installation or Windows/Linux staging and atomic replacement.
- **Log Redaction & Release Signing**: Release builds reduce Matrix SDK logging to `warning` to prevent leaking room IDs, homeserver URLs, or metadata; Android release APKs require signed release keystores verified by `scripts/verify-apk-signing.sh`.
- **OS Keystore & App Lock**: Sensitive App Lock PIN verifiers, failed-attempt lockout counters, and per-account session token backups are stored via `flutter_secure_storage` (Android Keystore, iOS/macOS Keychain, Linux `libsecret`, Windows Credential Manager, WebCrypto). Optional 4–6 digit PINs are derived with **PBKDF2-HMAC-SHA256 (100,000 iterations, 128-bit CSPRNG salt)** with persisted exponential lockout backoff (30s–300s), fail-closed storage error handling, and OS biometric unlock.
