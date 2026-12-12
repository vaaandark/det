#!/usr/bin/env python3
"""Static CI guardrail preventing silent `catch (_)` and empty `catch (...) {}`
blocks from returning to `app/lib/`.

Usage:
  python3 scripts/check-silent-catches.py --root app/lib --max-allowed 0
  python3 scripts/check-silent-catches.py --self-test
"""

from __future__ import annotations

import argparse
import pathlib
import re
import sys

SILENT_UNDERSCORE_RE = re.compile(r"\bcatch\s*\(\s*_(?:\s*,\s*_)?\s*\)")
EMPTY_CATCH_RE = re.compile(
    r"\bcatch\s*\([^)]*\)\s*\{\s*(?://[^\n]*\n\s*)*\}",
    re.MULTILINE,
)


def strip_line_comments(source: str) -> str:
    """Strips `// ...` comments while preserving line count for accurate reporting."""
    out_lines = []
    for line in source.splitlines():
        # Strip doc/line comments starting after optional whitespace.
        stripped = re.sub(r"//.*$", "", line)
        out_lines.append(stripped)
    return "\n".join(out_lines)


def scan_source(source: str, label: str = "<memory>") -> list[str]:
    cleaned = strip_line_comments(source)
    findings: list[str] = []

    for idx, line in enumerate(cleaned.splitlines(), start=1):
        if SILENT_UNDERSCORE_RE.search(line):
            findings.append(f"{label}:{idx}: silent `catch (_)` is disallowed; log with DetErrorLog")

    for match in EMPTY_CATCH_RE.finditer(cleaned):
        line_no = cleaned[: match.start()].count("\n") + 1
        findings.append(
            f"{label}:{line_no}: empty `catch (...) {{}}` block is disallowed; log or handle error"
        )

    return findings


def scan_directory(root: pathlib.Path) -> list[str]:
    findings: list[str] = []
    for path in sorted(root.rglob("*.dart")):
        if path.name.startswith("app_localizations"):
            continue
        findings.extend(scan_source(path.read_text(encoding="utf-8"), str(path)))
    return findings


def run_self_test() -> int:
    assert scan_source("try { f(); } catch (_) { x(); }") != []
    assert scan_source("try { f(); } catch (e) {}") != []
    assert scan_source("try { f(); } on Exception catch (e) {\n  // ignore\n}") != []
    assert scan_source("// doc about catch (_)\ntry { f(); } on Object catch (e, s) { log(e, s); }") == []
    print("check-silent-catches: self-test passed")
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description="Guard against silent catch blocks in Dart code.")
    parser.add_argument("--root", default="app/lib", help="Directory to scan")
    parser.add_argument("--max-allowed", type=int, default=0, help="Maximum allowed findings")
    parser.add_argument("--self-test", action="store_true", help="Run internal unit self-tests")
    args = parser.parse_args()

    if args.self_test:
        return run_self_test()

    findings = scan_directory(pathlib.Path(args.root))
    if len(findings) > args.max_allowed:
        print(
            f"ERROR: found {len(findings)} silent/empty catch blocks (max allowed: {args.max_allowed}):",
            file=sys.stderr,
        )
        for item in findings[:50]:
            print(f"  - {item}", file=sys.stderr)
        return 1

    print(f"check-silent-catches: clean ({len(findings)} findings, max {args.max_allowed})")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
