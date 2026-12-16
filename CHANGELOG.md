# Changelog

All notable changes to **det** are documented in this file. Format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and [Semantic Versioning](https://semver.org/).

## [0.5.0] - 2026-12-16

### Added
- **Native In-App MatrixRTC / LiveKit SFU Group Calls (`livekit_client`)**: Added `LiveKitGroupCallPage` using `livekit_client` (`lk.Room`, `lk.VideoTrackRenderer`, active-speaker highlight, screen-share stage, mute/camera/screen-share controls, and Element Call fallback). Group rooms automatically connect natively to homeserver-advertised MSC4143 LiveKit foci and fall back to P2P mesh calls when no SFU is configured.
- **One-Tap Save Received Stickers (`im.ponies.user_emotes`)**: Added "Add to my stickers" to sticker context menus (desktop popup & mobile bottom sheet) with URL deduplication, shortcode collision handling, and transparent re-upload for encrypted stickers.
- **Versioned Self-Healing Web PWA Service Worker (`det_sw.js`)**: Added a build-SHA-keyed static-shell cache (network-first for `index.html` / `flutter_bootstrap.js`, cache-first for `main.dart.js`, CanvasKit, bundled fonts, and `vodozemac` Wasm, never intercepting `/_matrix/`) with automatic old-cache purging on activation.

### Performance & Architecture
- **Thumbnail-First Inline Images & Pure-Dart BlurHash Placeholders**: Inline chat photos now load lightweight Matrix thumbnails first when available (upgrading seamlessly to full originals in the lightbox while keeping originals for stickers and animated GIF/WebP), and decode `xyz.amorgan.blurhash` into smooth cached GPU textures during download.
- **Stateful `CustomEmojiImage` Caching & Reconnect Recovery**: Refactored `CustomEmojiImage` to cache resolved thumbnail URIs across rebuilds, apply bounded `cacheWidth`, preserve GIF/WebP animation, and auto-retry on network reconnect.
- **Modularized `RoomInfoPage` & `SecurityPage`**: Extracted standalone, unit-tested `RoomInfoController`, `SecurityController`, and shared UI components (`room_info_widgets.dart`, `security_widgets.dart`).

## [0.4.7] - 2026-12-16

### Fixed
- **Matrix Sticker (`m.sticker`) Rendering in Chat Timeline**: Fixed `_EventRowState._isMedia` gating on `EventTypes.Message`, which caused incoming and outgoing `m.sticker` events to render as plain alt-text (`body`) instead of sticker images in both Stream and Bubble layouts. Stickers now render with `BoxFit.contain` (preserving transparent edges), alt-text hover tooltips, and MIME-aware filename extensions when saving from the lightbox.
- **Sticker Replies, Forwarding & Thread Rendering**: Added sticker thumbnail & label previews in composer reply banners and inline reply quotes, preserved `EventTypes.Sticker` (`url`/`info` or decrypted re-upload) in `forwardEventToRoom`, and rendered sticker and image events directly inside `ThreadPage` root cards and replies.

### Added
- **MSC2545 Subscribed Pack Rooms (`im.ponies.emote_rooms`)**: Extended `ImagePacks.load()` to load globally subscribed sticker and custom-emoji packs from `im.ponies.emote_rooms` account data (matching Cinny/Nheko), with per-pack source-room permission checks when managing images in the picker.

## [0.4.6] - 2026-12-16

### UI & Performance
- **Code Block Horizontal Overflow Cue (`MarkdownText`)**: Added a slim horizontal scrollbar (`Scrollbar`) and soft right-edge gradient fade to `_CodeBlockView` when code lines overflow on narrow mobile screens so scrollable blocks no longer look truncated.
- **Further CJK Font Subsetting (-0.60 MB gzip on Web)**: Tightened `tool/subset_cjk.py` and `NotoSansSC-400.ttf` to GB2312 Level-1 (3,755 most common Simplified Chinese hanzi + every glyph used in `app_zh.arb` + ASCII/punctuation), cutting `NotoSansSC-400.ttf` from `2.13 MB → 1.16 MB` raw (`1.34 MB → 0.74 MB` gzip) and reducing total bundled Web fonts to **2.01 MB gzip** (-64% vs. v0.4.3).

### Documentation & CI
- **Refreshed README Screenshots & CI Smoke Check**: Replaced self-referential CI demo text with natural everyday conversations in `docs/screenshots/` (with clean top date-pill framing and visible code-block scroll cues) and wired `generate_screenshots_test.dart` into the CI `checks` job.
- **Documented Web Non-`SharedArrayBuffer` E2EE Execution Model**: Explicitly documented in `README.md` and `SECURITY.md` why GitHub Pages runs with `crossOriginIsolated = false` and how `vodozemac` Wasm executes on the standard non-shared-memory copy path.

## [0.4.5] - 2026-12-16

### Performance & Packaging
- **Trimmed Redundant Bundled Fonts (-4.8 MB raw / -2.97 MB gzip on Web)**: Dropped duplicate static weights `NotoSansSC-500.ttf` (2.2 MB), `NotoSansSC-600.ttf` (2.2 MB), and `Inter-Medium.ttf` (408 KB), cutting Web bundled font transfer by **53%** (`5.58 MB → 2.61 MB` gzip) and shrinking every Android APK and desktop archive by ~4.8 MB while keeping crisp CJK, Inter, and Twemoji rendering.

### Release Engineering & Documentation
- **Automated Version & Release Asset Integrity Gates**: Extended `scripts/check-claims.py` and `.github/workflows/build.yml` to enforce `app/pubspec.yaml == app/lib/app.dart (detVersion) == CHANGELOG.md == git tag` on every tag build, validate all 8 release artifacts + `SHA256SUMS` before publishing, and verify the live published GitHub Release via `gh release view` after upload.
- **README UI Screenshots**: Added 4 high-DPI reproducible UI screenshots (`desktop-light.png`, `desktop-dark.png`, `mobile-rooms.png`, `mobile-chat.png`) rendered directly from the real Flutter widget tree (`app/test/tools/generate_screenshots_test.dart`) and embedded them in `README.md`.

## [0.4.4] - 2026-12-16

### Performance
- **O(1) Viewport Reaction Aggregation (`TimelineReactionIndex`)**: Replaced per-row `O(N)` reaction/redaction scans inside `ChatPage` with a memoized single-pass `TimelineReactionIndex` (plus a zero-allocation fast path for un-reacted messages), cutting 20-row viewport reaction aggregation over 1,000 events from ~12.2 ms to **0.11 ms** (~110× faster).
- **Chat Timeline & Room List Rendering Isolation**: Memoized `sendQueue` and `hasUnableToDecrypt` per timeline revision, pruned stale `_eventKeys`, deduplicated `findActiveJitsiCall` calls, cached `_threadCount()` and reply RegExps, dropped idle `AnimatedContainer` overhead on unselected message rows, wrapped message rows and `_RoomTile`s in `RepaintBoundary`, and hoisted `Localizations.localeOf(context)` out of per-tile builds (~17% faster 200-event scroll frames).
- **O(E + R) Nested Space Graph Traversal (`RoomListController.spaceMemberIds`)**: Replaced repeated recursive `roomInSpace` walks in `visibleRooms()`, `unreadRoomCount()`, and `spaceHasUnread()` with single-pass cycle-safe descendant set construction (10 nested Spaces × 200 rooms rebuilt in **2.20 ms** p95).
- **`MarkdownText` Plain-Text Fast Path**: Added zero-allocation line scanning for `_hasBlockStructure` and a direct `Text` fast path for plain chat prose without Markdown/link/mention/spoiler/math triggers.
- **SQLite WAL + Tuned Native PRAGMAs (Android, Linux & Windows)**: Enabled `PRAGMA journal_mode = WAL`, `synchronous = NORMAL`, `temp_store = MEMORY`, 16 MB page cache (`cache_size = -16000`), and `busy_timeout = 5000` on native database open.
- **Faster Cold Startup & Background Sliding Sync Decode**: Overlapped `AccountManager.load()`, `AppSettings.load()`, and `DetNotifications.init()` in parallel in `main.dart`, added `<link rel="preload">` hints for `flutter_bootstrap.js` and `main.dart.js` in `web/index.html`, eliminated redundant top-level Sliding Sync response map copying, and offloaded native Sliding Sync JSON decodes >= 64 KB to a background isolate via `compute()`.

## [0.4.3] - 2026-12-16

### Added
- **Multi-Platform Chaos & Fuzz Test Suite (`app/test/chaos/`)**: Added 19 deterministic, seeded chaos/fuzz/monkey test suites covering Android (scroll/tap `RenderIgnorePointer` deadlock invariants, soft-keyboard `viewInsets`, landscape flip, `PopScope` back, cold-start deferred notifications), Linux & Windows desktop (3-column split-pane, `Ctrl+K` palette, `Alt+↑/↓` cycling, mouse wheel, right-click menus, narrow/wide resize), Web responsive & browser runtime (`360px`–`1920px` breakpoints, adaptive sheets/dialogs, pure-Web headless Chrome execution), hostile federated Matrix events, protocol/parser fuzzing, and 50%-fault Sliding Sync / `MessageOutbox` retry storms.
- **Native Windows & Headless Chrome Chaos Gates in CI**: Wired `flutter test test/chaos/` directly into the `build windows` job and `flutter test --platform chrome test/chaos/web_browser_chaos_test.dart` into the `build web` job alongside Linux `checks`.

### Fixed
- **Pull-to-Refresh vs. Sliding Sync Background-Sync Race (`DetNetworkController.reconnectNow`)**: Prevented `reconnectNow()` from re-enabling legacy `client.backgroundSync = true` while `DetMatrixClient.suppressStandardSync` is active, avoiding sync-lock contention with MSC4186 Sliding Sync.
- **Federated Malformed Event & Media Layout Crash Hardening**: Eliminated unsafe `as String?`, `as num?`, `as Map?`, and non-finite `.toInt()` casts across `format.dart`, `sliding_sync_translator.dart`, `matrix_rtc_livekit.dart`, `app_updater.dart`, `push_service_io.dart`, `jitsi_call.dart`, `forward_sheet.dart`, `image_packs.dart`, `space_lobby_page.dart`, `megolm_key_file.dart`, `room_media_page.dart`, `attachments.dart`, and `media_players.dart`; fixed narrow-viewport `.clamp(min, max)` `ArgumentError`s in image/video bubbles, guarded `Uri.decodeComponent` against both `ArgumentError` and `FormatException` in `qr_scanner.dart`, and prevented local-echo (`~`) event IDs from prematurely clearing persisted `MessageOutbox` retry transaction IDs.

## [0.4.2] - 2026-12-16

### Fixed
- **Mobile Home List Unclickable After Scrolling (`SlidingSyncController.ensureRoomWindow`)**: Fixed an `ArgumentError` (`desired.clamp(29, total - 1)` when an MSC4186 Sliding Sync account has 1–29 rooms) thrown synchronously inside `RoomListPage`'s `ScrollNotification` listener during `ScrollPosition.beginActivity(IdleScrollActivity)`, which aborted `didEndScroll()` before `ScrollableState.setIgnorePointer(false)` ran and permanently trapped the room list in a scrollable-but-untappable state.
- **Room List Scroll Listener & Tile Identity Hardening**: Narrowed `RoomListPage` window-expansion listening to `ScrollUpdateNotification` with structured `DetErrorLog.warn` error isolation, and added stable `ValueKey('room:${item.id}')` keys to room tiles so live sync reorders cannot disrupt active taps.

## [0.4.1] - 2026-12-12

### Security & Supply Chain
- **SLSA Build Provenance Attestations**: All official `v0.4.1+` release artifacts now include GitHub SLSA / Sigstore build provenance attestations (`actions/attest-build-provenance`, verifiable with `gh attestation verify`).
- **Immutable CI Supply Chain**: Pinned every GitHub Action in `.github/workflows/build.yml` to full 40-character commit SHAs, pinned the Rust toolchain to `1.100.1`, and removed the mutable `latest` snapshot prerelease so `releases/latest` only points to verified tagged releases.
- **Real Rust `vodozemac` Megolm Key File Roundtrip in CI**: Added live end-to-end `exportClientRoomKeys` → `decryptMegolmKeyFile` (wrong-passphrase rejection + real AES-256-CTR decrypt) → `importClientRoomKeys` verification using the compiled native `vodozemac` library in the `real synapse interop` release gate.

### Architecture & Quality
- **Decoupled `RoomListController`**: Extracted standalone, widget-free `RoomListController` (recursive Space membership with cycle guard, Space unread aggregation, filter/query matching, invite-first sorting, and section partitioning) with dedicated unit tests, and split `room_list_page.dart` from 4,020 lines down to ~1,200 lines.
- **Critical-Module Coverage Gates**: Added per-module LCOV floors (`--min-module`) covering `app_lock`, `secure_store`, `message_outbox`, `sliding_sync`, `sliding_sync_translator`, `app_updater`, `megolm_key_file`, `crypto_recovery`, and `room_list_controller`.
- **Artifact-Verified Documentation Claims**: Aligned `README.md`, `docs/cinny-parity.md`, and `docs/protocol-support.md` with actual shipping behavior (Web = JS + CanvasKit + `vodozemac` Wasm; MatrixRTC = 🟡 handoff; SQLCipher = ⬜), documented SDK upgrade debt (`TODO(sdk-debt)`), and added `scripts/check-claims.py` (including built `app/build/web` bundle verification in CI).

## [0.4.0] - 2026-12-12

### Security
- **OS Keystore / Keychain Vault (`SecureStore`)**: Added `flutter_secure_storage` (Android Keystore, iOS/macOS Keychain, Linux `libsecret`, Windows Credential Manager, WebCrypto) to store App Lock PIN verifiers, lockout counters, and per-account session token backups.
- **PBKDF2-HMAC-SHA256 PIN KDF & Lockout**: Upgraded `AppLockService` from single-round SHA-256 to RFC 2898 **PBKDF2-HMAC-SHA256 (100,000 iterations, 128-bit CSPRNG salt, 256-bit derived key)** with transparent migration from legacy `SharedPreferences` hashes, persisted exponential lockout backoff (30s → 60s → 120s → 300s after 5 wrong PINs), and **fail-closed** enforcement on keystore read errors.

### Added
- **Real Matrix Synapse CI Interoperability Suite (incl. Live E2EE)**: Added an automated `real synapse interop` GitHub Actions release gate (`scripts/start-synapse-interop.sh` pinned by digest + `scripts/build-vodozemac-linux.sh` + `app/test/interop/synapse_interop_test.dart`) running 8 end-to-end two-user suites against a real Docker Synapse server: MSC4186 Simplified Sliding Sync Pydantic validation, room create/invite/join, send/reply/edit/react/redact, duplicate-`txid` idempotency proof, Spaces, server-side search, **real bidirectional Rust `vodozemac` Olm + Megolm encrypted message roundtrips (with wire-level ciphertext verification & MSC4186 decryption)**, password UIA device deletion, and `/v3/sync` fallback.
- **Fixed Standard-Sync Foreground Refresh Race**: Fixed `SlidingSyncController.syncOnce(client, timeout: Duration.zero)` blocking up to 30 seconds behind an already-in-flight background `/v3/sync?timeout=30000` long-poll after falling back from MSC4186 to standard sync.
- **Explicit `txid` Send Idempotency (`MessageOutbox`)**: Routed outgoing text, edits, replies, threads, attachments, voice notes, stickers, locations, reactions, forwards, and redactions through client-managed `det_tx_*` transaction IDs with in-flight double-tap coalescing and persisted failure-retry `txid` reuse across restarts.
- **Zero Silent Catch Guardrail**: Added `DetErrorLog` structured logging and CI script `scripts/check-silent-catches.py --max-allowed 0` to prevent silent `catch (_)` or empty `catch (...) {}` regressions.
- **Automated Release Notes & Update Channel Discipline**: Added `scripts/extract-changelog.py` to populate GitHub Releases directly from `CHANGELOG.md`, automatically flag `-rc`/`-beta` tags as prereleases, and keep `AppUpdater` stable-channel builds from prompting on draft or prerelease builds.

### Changed
- **Modularized `chat_page.dart`**: Split the 6,307-line monolith into 5 cohesive modules (`chat_page.dart`, `chat_page_actions.dart`, `chat_event_row.dart`, `chat_reactions.dart`, `chat_composer.dart`).
- **Eliminated 180 Silent `catch (_)` Blocks**: Replaced every silent `catch (_)` across `app/lib/` with structured `DetErrorLog.warn` / `DetErrorLog.debug` diagnostics.

## [0.3.0] - 2026-12-12

### Added
- **MSC4186 Simplified Sliding Sync**: Native `SlidingSyncController` + stateless Synapse-compatible `SlidingSyncBody` translator with dedicated `rooms`, `invites`, and `spaces` lists, dynamic room subscriptions, `M_UNKNOWN_POS` recovery, runtime 404 auto-fallback to `/v3/sync`, and DevTools sync engine switcher.
- **Matrix Native OIDC / MAS (MSC2964 / MSC2966)**: PKCE login discovery and loopback/web callback flow with seamless fallback to legacy SSO and password login.
- **MSC3814 Dehydrated Devices**: Automatic offline E2EE device hydration & recovery alongside SSSS secret storage.
- **MatrixRTC / LiveKit (MSC4143) & Live Location (MSC3672)**: Well-known `rtc_foci` discovery, OpenID → `lk-jwt-service` token exchange, Element Call handoff, and live location beacon sharing with timeline collapsing.
- **Android Native Enhancements**: `MessagingStyle` stacked per-room notifications with inline Reply & Mark-as-Read actions, plus Android launcher long-press Conversation Shortcuts.
- **Testing & Performance Benchmark Architecture**:
  - 4-layer Element X / Cinny test pyramid (233 tests) backed by stateful in-process `MockMatrixHomeserver`.
  - Automated CI LCOV coverage reporting & non-regression gates (`Overall >= 52%`, `core >= 56%`, `ui >= 72%`; current real baseline **56.9% overall / 61.2% core / 78.5% ui / 93.6% search**).
  - L5 performance benchmark suite (`make bench`) covering 4 Dart VM protocol benchmarks and 13 Flutter engine & UI scale benchmarks (120 rooms, 200-event timelines, 1,000-event search) with CI regression budgets.

### Performance
- **EmojiCatalog search**: Pre-cached lowercased labels/keywords and zero-allocation word-prefix matching cut 4-query Twemoji search p95 from `10.05 ms` to **`2.89 ms` (3.5× faster)**.
- **RoomListPage**: Migrated eager `ListView(children: ...)` to lazy `ListView.builder` with pre-computed sort keys and single-pass section partitioning.
- **MarkdownText**: Hoisted 10 per-line inline `RegExp` allocations to static compiled constants and added an ASCII fast-reject path in `countEmojiOnly`.

### Fixed
- Eliminated cold-start `/v3/sync` race before MSC4186 capability probe via `DetMatrixClient.suppressStandardSync` and routed all foreground refreshes through `SlidingSyncController.syncOnce`.
- Fixed 4 `Timeline.cancelSubscriptions()` leaks, multi-account cache isolation, `SearchPage` concurrent query races, and `m.login.dummy` UIA device deletion.
- Fixed `AppUpdater` clobbering `HttpOverrides` (in-app `DetProxy`), `CommandPalette` footer overflow, `DetVoip.detachClient` build-lock race, and `RoomListPage` long-press `RenderSliverList` menu anchoring.

## [0.2.x] - 2026-12-09 – 2026-12-11

### Highlights
- Cross-platform Flutter release across **Android, Linux, Windows, and Web (CanvasKit + `vodozemac` Wasm on GitHub Pages)**.
- Built-in `vodozemac` E2EE on all 4 platforms, SAS emoji & QR verification, encrypted Megolm key import/export, and PIN + biometric App Lock.
- Telegram-style link previews with SSRF protection, jumbo emojis, inline mobile emoji/sticker board (MSC2545), voice recording with waveforms (MSC3245), polls (MSC3381), threads (MSC3440), Spaces lobby, `Ctrl+K` command palette, 1:1 WebRTC & Jitsi calls, desktop HTTP proxy, UnifiedPush, and SHA-256 verified in-app updates.
