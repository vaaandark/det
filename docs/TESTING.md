# Testing Architecture & Coverage Guide

`det` follows a 4-layer testing pyramid inspired by **Element X** and **Cinny**:

## Test Pyramid

| Layer | Location | Scope | Command |
| --- | --- | --- | --- |
| **L1 Core & Protocol** | `app/test/core/`, `sliding_sync_test.dart`, `accounts_test.dart`, `sso_session_test.dart`, `slash_commands_test.dart`, `desktop_updater_test.dart` | MSC4186 Simplified Sliding Sync + Synapse `SlidingSyncBody` compliance, legacy `/v3/sync` fallback, network monitor, E2EE/Megolm key backup & recovery, OIDC PKCE, proxy routing, drafts, app lock, image packs (MSC2545), SSRF-safe URL preview parsing | `make test-core` |
| **L2 Component & Screen** | `app/test/chat/`, `app/test/rooms/`, `app/test/settings/`, `app/test/search/`, `app/test/login/`, `markdown_text_test.dart`, `theme_test.dart`, `login_page_test.dart`, `l10n_test.dart`, `ux_regressions_test.dart` | Interactive widget tests for chat components (timeline event rendering, long-press actions, slash commands, autocomplete, emoji/sticker board, reaction picker, live location & cards, polls, threads, Jitsi, members drawer, message forwarding, staged attachments, voice/call banners), rooms (`RoomListPage`, `RoomInfoPage`, `SpaceLobbyPage`, `Ctrl+K` command palette, permissions editor, DM dialog, avatars), search (global pagination & local E2EE timeline search), login (validation, password/register UIA, error codes), and settings (security/UIA, SAS/SSSS verification, AppLock PIN gate & sheet, update dialog, profile, proxy, push keywords, UnifiedPush, ignored users, DevTools) | `make test-ui` |
| **L3 End-to-End Integration** | `app/test/integration/` | Multi-step flows against a stateful in-process `MockMatrixHomeserver` (MSC4186 RoomList → ChatPage → send/receive → `M_UNKNOWN_POS` recovery with 0 `/v3/sync` requests, runtime 404 fallback, offline→online recovery, `DetRoot` multi-account lifecycle & cache hygiene, and a responsive Mobile/Desktop × Light/Dark × EN/ZH layout matrix) | `make test-integration` |
| **L4 Live Synapse Interop & CI Gates** | `app/test/interop/synapse_interop_test.dart`, `scripts/start-synapse-interop.sh`, `scripts/check-coverage.py`, `scripts/check-silent-catches.py`, `scripts/check-claims.py` | Live Docker Matrix Synapse (pinned by digest) two-user interoperability including bidirectional Rust `vodozemac` Olm + Megolm E2EE, MSC4186 Sliding Sync, duplicate-`txid` idempotency, Spaces, search, password UIA, and `/v3/sync` fallback; plus automated LCOV coverage, zero-silent-catch, and doc-claim verification gates | `make test-interop` / `make coverage` |
| **L5 Performance Benchmarks** | `app/tool/bench_protocol.dart`, `app/test/perf/benchmarks_test.dart` | Dart VM protocol throughput/p95 benchmarks (MSC4186 Sliding Sync cold/delta translation & JSON decode/encode) + Flutter Engine & UI scale benchmarks (120 rooms RoomList/CommandPalette, 200-event ChatPage mount/scroll/autocomplete, 1,000-event timeline search, 1,900+ emoji search, 150 KB HTML preview parse, MarkdownText batch) with automated regression budgets | `make bench` |

## Shared Test Harness (`app/test/helpers/`)

- **`mock_homeserver.dart`** (`MockMatrixHomeserver`): Stateful Matrix Client-Server mock implementing MSC4186 Simplified Sliding Sync (with strict Synapse Pydantic `SlidingSyncBody` validation), legacy `/v3/sync`, messaging, redactions, state updates, relations, user directory, public rooms, push rules, profiles, and UIA (`m.login.dummy` & `m.login.password`).
- **`test_app.dart`**: `createTestClient` (using `sqflite_common_ffi`'s `databaseFactoryFfiNoIsolate` with `singleInstance: false` to avoid Flutter `FakeAsync` isolate deadlocks), `pumpDetApp`, `flushMatrixAsync`, and `clearTestToasts`.

## Coverage Governance

CI runs `flutter test --coverage` on every push and pull request and executes `scripts/check-coverage.py` to:
1. Exclude generated localization files (`app_localizations*.dart`) and platform-only stubs (`*_web.dart`, `*_stub.dart`, `main.dart`).
2. Publish a per-layer Markdown coverage table and lowest-covered module list to the GitHub Actions job summary, and upload `coverage-lcov` as a workflow artifact.
3. Enforce minimum coverage floors across both layers (**Overall >= 52%**, **`core/` >= 56%**, **`ui/` >= 72%**) and **critical security/sync/updater modules** (`--min-module` gates on `app_lock`, `secure_store`, `message_outbox`, `sliding_sync`, `sliding_sync_translator`, `app_updater`, `megolm_key_file`, `crypto_recovery`) so UI coverage cannot mask untested protocol or security paths.

Live per-commit test counts and LCOV line coverage tables are published directly into each GitHub Actions Job Summary (`coverage-lcov` artifact) rather than frozen as static numbers in documentation.

## Performance Benchmarks (`make bench`)

CI executes both benchmark suites on every push/PR, publishes Markdown tables into the GitHub Actions job summary, uploads `perf-protocol.json`, and enforces p95 / frame-budget non-regression gates:

- **Protocol VM Benchmarks** (`app/tool/bench_protocol.dart`):
  - MSC4186 request build + JSON encode (10 active subs): **~0.15 ms p95** (budget `2.0 ms`, ~9.7k ops/s)
  - MSC4186 delta translate (20 rooms × 5 events): **~0.50 ms p95** (budget `10.0 ms`, ~3.3k ops/s)
  - MSC4186 cold translate (100 rooms × 15 events): **~1.08 ms p95** (budget `25.0 ms`, ~1.2k ops/s)
  - MSC4186 UTF-8 JSON decode + translate (100 × 15): **~4.06 ms p95** (budget `60.0 ms`, ~348 ops/s)
- **Engine & UI Scale Benchmarks** (`app/test/perf/benchmarks_test.dart`):
  - `EmojiCatalog.search` (4 EN/ZH queries over full Twemoji catalog): **~3.0 ms p95** (budget `30 ms`)
  - `parseHtmlLinkPreview` (~150 KB HTML head): **~0.14 ms p95** (budget `50 ms`)
  - `searchTimelineLocally` (1,000 events): **~2.13 ms p95** (budget `80 ms`)
  - `summarizeReactions` (200 reactions / 1,000 events): **~0.52 ms p95** (budget `40 ms`)
  - `collapseLiveBeacons` (500 updates → 5 sessions): **~0.08 ms p95** (budget `15 ms`)
  - `RoomListPage` @ 120 rooms (mount / live search / Unread toggle) & `CommandPalette` fuzzy filter
  - `ChatPage` @ 200 mixed timeline events (mount / 5× scroll drag / `/sh` autocomplete / 50-block `MarkdownText` batch)
