# Contributing to det

Thanks for your interest in contributing to **det**! This guide covers local setup, code standards, testing, and how to submit a pull request.

## Prerequisites

- **Flutter**: pinned in [`.flutter-version`](.flutter-version)
- **Rust toolchain**: required to build `flutter_vodozemac` (Olm/Megolm E2EE)
- **Platform native dependencies**:
  - **Linux**: `clang cmake ninja-build pkg-config libgtk-3-dev liblzma-dev libmpv-dev`
  - **Windows**: Visual Studio 2022 (Desktop development with C++) — see [docs/windows-dev.md](docs/windows-dev.md)
  - **Android**: Android SDK + JDK 17
  - **Web**: Chrome / Chromium

## Local Setup

```bash
make setup        # flutter pub get + flutter gen-l10n
make hooks        # enable git pre-commit checks
make run          # run Linux desktop build (Web: make run-web)
```

## Architecture & Coding Rules

Before making changes, review [docs/architecture.md](docs/architecture.md) and [docs/protocol-support.md](docs/protocol-support.md). Key invariants enforced across the codebase:

1. **Layer separation**:
   - `app/lib/core/` — UI-independent Matrix protocol, sync, E2EE, notifications, proxy, and storage services.
   - `app/lib/features/` — feature screens (`login`, `rooms`, `chat`, `search`, `settings`).
   - `app/lib/ui/` — shared theme tokens (`context.det`), adaptive overlays, Markdown/KaTeX renderer, and avatars.
2. **Resource lifecycle**: Every `room.getTimeline()` call MUST release subscriptions via `timeline.cancelSubscriptions()` in `dispose()` / `finally` (enforced by static guardrail tests).
3. **Multi-account isolation**: Caches, drafts, notifications, and shortcuts MUST clear or verify client ownership on account switch / logout.
4. **No standard `/v3/sync` leaks**: Foreground refreshes MUST go through `SlidingSyncController.syncOnce(client)` instead of raw `client.oneShotSync()`.
5. **Localization (EN + ZH)**: Never hardcode user-facing strings. Add keys to both `app/lib/l10n/app_en.arb` and `app/lib/l10n/app_zh.arb`, run `make gen`, and keep `l10n_test.dart` passing.
6. **Secrets hygiene**: Never commit credentials, tokens, or private homeserver URLs (`.env.local` is gitignored; `./scripts/check-secrets.sh` runs in CI).

## Verification Before Opening a PR

Run the full quality gate locally:

```bash
make format       # dart format lib test tool
make check        # format check + flutter analyze + flutter test + secret scan
make bench        # Dart VM protocol benchmarks + Flutter UI scale benchmarks
```

For targeted runs during development, see [docs/TESTING.md](docs/TESTING.md) (`make test-core`, `make test-ui`, `make test-integration`, `make test-perf`).

CI additionally runs `flutter test --coverage` and enforces minimum LCOV floors (**Overall >= 52%**, **`core/` >= 56%**, **`ui/` >= 72%**) plus p95 performance budgets.

## Commit & Pull Request Guidelines

- Follow **Conventional Commits** (`feat:`, `fix:`, `perf:`, `test:`, `docs:`, `refactor:`, `chore:`), with an optional scope such as `fix(sliding-sync):` or `feat(chat):`.
- Keep PRs focused on a single concern. Include screenshots or screen recordings for UI changes (both light/dark or mobile/desktop where relevant).
- Add regression tests for every bug fix and unit/widget tests for every new feature.
