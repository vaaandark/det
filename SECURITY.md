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
- **Web E2EE Execution Model (`crossOriginIsolated = false`)**: The hosted Web build on GitHub Pages cannot set custom `Cross-Origin-Opener-Policy` / `Cross-Origin-Embedder-Policy` headers (and enabling `COEP: require-corp` would block cross-origin Matrix media from federated homeservers that do not send `CORP: cross-origin`). Consequently, `SharedArrayBuffer` is unavailable and `vodozemac` Wasm runs on the standard non-shared-memory copy path; cryptographic correctness is unchanged, but memory isolation relies on the browser origin sandbox rather than cross-origin isolation.
- **Multi-Account Isolation**: Each account uses an isolated SQLite / IndexedDB store (`det_<accountId>`); switching accounts or logging out clears in-memory caches, pending attachments, URL previews, notifications, and shortcuts.
- **URL Preview SSRF Protection**: Client-side OpenGraph fallback validates URL schemes (`http`/`https` only), resolves host DNS before connecting, blocks loopback, private RFC1918, CGNAT, link-local, and `.local`/`.internal` hosts, and caps downloaded bytes.
- **Verified In-App Updates & Build Provenance**: Official releases are published exclusively from verified `v*` tags (no mutable `latest` snapshot prerelease). Every release artifact is signed with GitHub SLSA Build Provenance attestations (`actions/attest-build-provenance`, verifiable via `gh attestation verify`), and all CI GitHub Actions + Rust/Synapse toolchains are pinned to immutable commit SHAs / digests. In-app downloads verify against `SHA256SUMS` before staging; on Android, the OS additionally enforces release keystore signature continuity across upgrades. Note that desktop in-app updates do not yet verify offline Sigstore/Minisign signatures in-app (same-origin `SHA256SUMS` defends against corruption/MITM, not repository takeover).
- **Log Redaction & Release Signing**: Release builds reduce Matrix SDK logging to `warning` to prevent leaking room IDs, homeserver URLs, or metadata; Android release APKs require signed release keystores verified by `scripts/verify-apk-signing.sh`.
- **OS Keystore & App Lock**: App Lock PIN verifiers (derived with **PBKDF2-HMAC-SHA256, 100,000 iterations, 128-bit CSPRNG salt**), persisted exponential lockout counters (30s–300s), and per-account session recovery credentials (`accessToken` + `deviceId`) are stored in `flutter_secure_storage` (Android Keystore, iOS/macOS Keychain, Linux `libsecret`, Windows Credential Manager, WebCrypto) with fail-closed behavior on keystore read errors.
- **Local Database Threat Model (Known Limitation)**: Synced timeline history, the Matrix SDK's active session copy, and pickled Olm/Megolm keys live in `MatrixSdkDatabase` (`sqflite` on native platforms / IndexedDB on Web) inside the OS app-private sandbox, and are **not yet encrypted at rest with SQLCipher**. Vaulting session credentials in `SecureStore` enables session recovery across database clears and isolates App Lock verifiers, but does not protect local SQLite files against an attacker who already has root/filesystem access to the app sandbox. Full at-rest database encryption (SQLCipher) is tracked as a future hardening milestone.
