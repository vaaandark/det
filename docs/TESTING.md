# Testing Architecture & Coverage Guide

`det` follows a 4-layer testing pyramid inspired by **Element X** and **Cinny**:

## Test Pyramid

| Layer | Location | Scope | Command |
| --- | --- | --- | --- |
| **L1 Core & Protocol** | `app/test/core/`, `sliding_sync_test.dart`, `accounts_test.dart`, `sso_session_test.dart`, `slash_commands_test.dart`, `desktop_updater_test.dart` | MSC4186 Simplified Sliding Sync + Synapse `SlidingSyncBody` compliance, legacy `/v3/sync` fallback, network monitor, E2EE/Megolm key backup & recovery, OIDC PKCE, proxy routing, drafts, app lock, image packs (MSC2545), SSRF-safe URL preview parsing | `make test-core` |
| **L2 Component & Screen** | `app/test/chat/`, `app/test/rooms/`, `app/test/settings/`, `app/test/search/`, `app/test/login/`, `markdown_text_test.dart`, `theme_test.dart`, `login_page_test.dart`, `l10n_test.dart`, `ux_regressions_test.dart` | Interactive widget tests for chat components (timeline event rendering, long-press actions, slash commands, autocomplete, emoji/sticker board, reaction picker, live location & cards, polls, threads, Jitsi, members drawer, message forwarding, staged attachments, voice/call banners), rooms (`RoomListPage`, `RoomInfoPage`, `SpaceLobbyPage`, `Ctrl+K` command palette, permissions editor, DM dialog, avatars), search (global pagination & local E2EE timeline search), login (validation, password/register UIA, error codes), and settings (security/UIA, SAS/SSSS verification, AppLock PIN gate & sheet, update dialog, profile, proxy, push keywords, UnifiedPush, ignored users, DevTools) | `make test-ui` |
| **L3 End-to-End Integration** | `app/test/integration/` | Multi-step flows against a stateful in-process `MockMatrixHomeserver` (MSC4186 RoomList → ChatPage → send/receive → `M_UNKNOWN_POS` recovery with 0 `/v3/sync` requests, runtime 404 fallback, offline→online recovery, `DetRoot` multi-account lifecycle & cache hygiene, and a responsive Mobile/Desktop × Light/Dark × EN/ZH layout matrix) | `make test-integration` |
| **L4 Live Smoke & CI Coverage** | `app/tool/smoke_*.dart`, `scripts/check-coverage.py`, `.github/workflows/build.yml` | Live homeserver smoke tests (`make smoke`, `make smoke-crypto`, `make smoke-features`) plus automated `flutter test --coverage` LCOV reporting and non-regression thresholds in CI | `make coverage` |

## Shared Test Harness (`app/test/helpers/`)

- **`mock_homeserver.dart`** (`MockMatrixHomeserver`): Stateful Matrix Client-Server mock implementing MSC4186 Simplified Sliding Sync (with strict Synapse Pydantic `SlidingSyncBody` validation), legacy `/v3/sync`, messaging, redactions, state updates, relations, user directory, public rooms, push rules, profiles, and UIA (`m.login.dummy` & `m.login.password`).
- **`test_app.dart`**: `createTestClient` (using `sqflite_common_ffi`'s `databaseFactoryFfiNoIsolate` with `singleInstance: false` to avoid Flutter `FakeAsync` isolate deadlocks), `pumpDetApp`, `flushMatrixAsync`, and `clearTestToasts`.

## Coverage Governance

CI runs `flutter test --coverage` on every push and pull request and executes `scripts/check-coverage.py` to:
1. Exclude generated localization files (`app_localizations*.dart`) and platform-only stubs (`*_web.dart`, `*_stub.dart`, `main.dart`).
2. Publish a per-layer Markdown coverage table and lowest-covered module list to the GitHub Actions job summary, and upload `coverage-lcov` as a workflow artifact.
3. Enforce minimum coverage floors (**Overall >= 52%**, **`core/` >= 56%**, **`ui/` >= 72%**) so coverage never silently regresses.

### Verified CI Coverage Baseline (LCOV, 230 tests)

| Layer | Covered / Total Lines | Coverage |
| --- | ---: | ---: |
| `l10n` | 1 / 1 | **100.0%** |
| `features/search` | 309 / 330 | **93.6%** |
| `ui` | 958 / 1,221 | **78.5%** |
| `core` | 1,748 / 2,858 | **61.2%** |
| `features/login` | 362 / 606 | **59.7%** |
| `app` | 130 / 231 | **56.3%** |
| `features/chat` | 4,577 / 8,430 | **54.3%** |
| `features/settings` | 1,504 / 2,826 | **53.2%** |
| `features/rooms` | 2,235 / 4,264 | **52.4%** |
| **TOTAL** | **11,824 / 20,767** | **56.9%** |
