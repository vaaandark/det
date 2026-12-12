# Architecture Overview

This document describes `det`'s module layering, MSC4186 Sliding Sync dataflow, multi-account isolation guarantees, native platform bridges, and testing/performance architecture.

## 1. High-Level Architecture

```mermaid
flowchart LR
  UI["features/* & ui/*\n(RoomList, Chat, Search, Settings, Login)"]
  CORE["core/* Services\n(SlidingSync, NetworkMonitor, VoIP, Notifications, Updater, Proxy)"]
  CLIENT["DetMatrixClient\n(matrix Dart SDK + suppressStandardSync)"]
  CRYPTO["vodozemac\n(Native FFI / Web WASM)"]
  DB["Per-Account Storage\n(SQLite / IndexedDB)"]
  HS["Matrix Homeserver\n(MSC4186 / v3 Sync / OIDC / LiveKit)"]

  UI --> CORE
  UI --> CLIENT
  CORE --> CLIENT
  CLIENT --> CRYPTO
  CLIENT --> DB
  CORE --> HS
  CLIENT --> HS
```

## 2. Directory Layering

```text
app/lib/
├── main.dart                     Entry point, proxy/settings/notifications init
├── app.dart                      DetRoot (multi-account lifecycle), AuthGate, AppLockGate
├── core/                         UI-independent protocol & platform services
│   ├── accounts.dart             Multi-account registry & active account persistence
│   ├── det_client.dart           DetMatrixClient (standard /sync suppression, importantStateEvents)
│   ├── sliding_sync.dart         MSC4186 SlidingSyncController (probe, windowing, M_UNKNOWN_POS, 404 fallback)
│   ├── sliding_sync_translator.dart Stateless Synapse MSC4186 request builder & SyncUpdate translator
│   ├── crypto*.dart              vodozemac conditional import (FFI native / Web WASM)
│   ├── database/                 SQLite (mobile/desktop) & IndexedDB (Web)
│   ├── network_monitor.dart      App lifecycle + Android NetworkCallback instant socket reset
│   ├── proxy_config*.dart        Direct / system / manual HTTP proxy with live client rebuild
│   ├── notifications.dart        Android MessagingStyle stacked notifications, inline reply & mark-read
│   ├── conversation_shortcuts.dart Android launcher long-press conversation shortcuts
│   ├── push_service*.dart        Android UnifiedPush distributor & Matrix HTTP pusher
│   ├── background_client*.dart   Headless isolate Matrix client for background push & inline reply
│   ├── voip_manager.dart         MSC2746 1:1 WebRTC call state machine
│   ├── matrix_rtc_livekit.dart   MSC4143/MSC4195 LiveKit SFU discovery & OpenID JWT exchange
│   ├── app_lock.dart             PBKDF2-HMAC-SHA256 PIN KDF, lockout backoff, fail-closed & OS biometrics
│   ├── secure_store.dart         OS Keystore / Keychain vault (`flutter_secure_storage`) for PIN & session backup
│   ├── message_outbox.dart       Explicit `det_tx_*` send idempotency, double-tap coalescing & persisted retries
│   ├── error_log.dart            Structured `DetErrorLog` replacing silent `catch (_)` blocks
│   ├── app_updater*.dart         GitHub Release check, SHA-256 verification & self-replace updater
│   ├── share_receiver*.dart      Android share intent receiver
│   ├── drafts.dart               Per-account / per-room persisted composer drafts
│   └── settings.dart             Theme, layout, locale, privacy & sync transport preferences
├── features/
│   ├── login/                    Password, registration token UIA, OIDC/MAS (PKCE), multi-IdP SSO
│   ├── rooms/                    Lazy RoomListPage, Space rail & SpaceLobbyPage, Ctrl+K CommandPalette, RoomInfo, Permissions, Media gallery
│   ├── chat/                     ChatPage timeline, inline EmojiBoard, paste/drop attachments, voice recorder, polls, live location, threads, Jitsi & call pages
│   ├── search/                   Hybrid server `/search` + local decrypted E2EE timeline search
│   └── settings/                 Profile, E2EE Security & UIA, SAS/QR Verification, Dehydrated Devices, Proxy, Updater, UnifiedPush, DevTools
├── ui/                           Theme tokens (`context.det`), Markdown/KaTeX renderer, adaptive sheets/menus, avatars
└── l10n/                         EN + ZH ARB catalogs & generated `AppLocalizations`
```

## 3. MSC4186 Simplified Sliding Sync Dataflow

1. **Cold-start protection**: `DetMatrixClient.suppressStandardSync = true` blocks the SDK's unconditional initial `/_matrix/client/v3/sync` during `Client.init()` while `SlidingSyncController` probes `/_matrix/client/versions` for `org.matrix.simplified_msc3575`.
2. **Stateless requests**: Every POST to `/_matrix/client/unstable/org.matrix.simplified_msc3575/sync` sends the full `lists` (`rooms`, `invites`, `spaces`), active `room_subscriptions` (for open `ChatPage`), and `extensions` (`e2ee`, `to_device`, `account_data`, `receipts`, optional room-scoped `typing`) with `enabled: true` — matching Synapse's strict `SlidingSyncBody` Pydantic schema.
3. **Resilience**:
   - `400 M_UNKNOWN_POS` resets `pos` cleanly without losing cached local history (`limited` downgrade when cached last event is still present).
   - `404 M_UNRECOGNIZED` / unsupported homeservers automatically fall back to legacy `/_matrix/client/v3/sync` and cache the capability.
   - All foreground UI refreshes route through `SlidingSyncController.syncOnce(client)` instead of raw `client.oneShotSync()`.

## 4. Multi-Account & Resource Isolation

- Each account receives an isolated database (`det` / `det_<accountId>`).
- On account switch or logout, `DetRoot` detaches `SlidingSyncController`, `DetNetworkController`, `DetVoip`, `PushService`, and `RecentEmojis` (with client-identity ownership guards), clears `UrlPreviewService`, `DetNotifications`, `ConversationShortcuts`, and `LiveLocationController`, and disposes the old `Client` before initializing the target account.
- Every `room.getTimeline()` caller must release subscriptions via `timeline.cancelSubscriptions()` on dispose/exit (enforced by tests).

## 5. Adaptive Layout & Rendering Performance

- **Breakpoints**: Wide desktop (`>= 900px`) uses a 3-column layout (Space rail + lazy `ListView.builder` room list + chat pane + optional members drawer); narrow mobile uses stacked navigation with an inline docked emoji panel below the composer.
- **Hot-path optimizations**: Lazy room list building with pre-computed sort keys, static compiled regexes + ASCII fast-reject in `MarkdownText`, pre-lowercased zero-allocation word-prefix search in `EmojiCatalog`, and single-pass live beacon collapsing.
- **Typography**: Bundled font subsetting & Windows text rendering details are documented in [windows-text.md](windows-text.md).

## 6. Native Platform Bridges

- **Android (`app/android/.../MainActivity.kt`)**: `ConnectivityManager.NetworkCallback`, Photo Picker & Android 10+ scoped `MediaStore` saves, AAC `MediaRecorder` with live amplitude waveform, `FileProvider` APK installer, `BiometricPrompt`, `ShortcutManagerCompat` conversation shortcuts, share intents, and call permissions.
- **Linux (`app/linux/runner/my_application.cc`) & Windows (`app/windows/runner/flutter_window.cpp`)**: Native clipboard image/file paste (`gtk_clipboard` / `CF_HDROP`) and OS drag-and-drop file upload.
- **Web (`app/web/`)**: DOM paste/drag-and-drop, Web OIDC/SSO callback state, self-healing boot loader, and `vodozemac` WASM (`app/web/pkg/`).

## 7. Verification & Benchmarks

See [TESTING.md](TESTING.md) for the full L1–L5 test pyramid, CI LCOV coverage governance (`scripts/check-coverage.py`), and Dart VM + Flutter UI performance benchmarks (`make bench`).
