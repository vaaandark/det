#!/usr/bin/env python3
"""Extracts the release notes section for a given version tag from CHANGELOG.md.

Usage:
  python3 scripts/extract-changelog.py --tag v0.4.0 --changelog CHANGELOG.md --out release-notes.md
  python3 scripts/extract-changelog.py --self-test
"""

from __future__ import annotations

import argparse
import pathlib
import re
import sys


def extract_section(changelog_text: str, tag: str) -> str | None:
    version = tag.strip().lstrip("vV")
    if not version:
        return None
    header_re = re.compile(
        rf"^##\s+\[?{re.escape(version)}\]?(?:\s+-\s+.*)?\s*$",
        re.MULTILINE,
    )
    match = header_re.search(changelog_text)
    if not match:
        return None
    start = match.end()
    next_header = re.search(r"^##\s+\[?", changelog_text[start:], re.MULTILINE)
    end = start + next_header.start() if next_header else len(changelog_text)
    body = changelog_text[start:end].strip()
    return body if body else None


def run_self_test() -> int:
    sample = """# Changelog

## [Unreleased]

- Pending item

## [0.4.0] - 2026-12-12

### Security
- Added PBKDF2-HMAC-SHA256

## [0.3.0] - 2026-12-11

### Added
- Test pyramid
"""
    sec = extract_section(sample, "v0.4.0")
    assert sec is not None and "PBKDF2-HMAC-SHA256" in sec
    assert "Test pyramid" not in sec
    assert extract_section(sample, "v9.9.9") is None
    print("extract-changelog: self-test passed")
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description="Extract release notes from CHANGELOG.md.")
    parser.add_argument("--tag", help="Git tag (e.g. v0.4.0)")
    parser.add_argument("--changelog", default="CHANGELOG.md", help="Path to CHANGELOG.md")
    parser.add_argument("--out", help="Optional output file path (defaults to stdout)")
    parser.add_argument("--self-test", action="store_true", help="Run internal unit self-tests")
    args = parser.parse_args()

    if args.self_test:
        return run_self_test()

    if not args.tag:
        print("error: --tag is required", file=sys.stderr)
        return 2

    text = pathlib.Path(args.changelog).read_text(encoding="utf-8")
    section = extract_section(text, args.tag)
    if section is None:
        print(
            f"error: no release notes section found for {args.tag} in {args.changelog}",
            file=sys.stderr,
        )
        return 1

    if args.out:
        pathlib.Path(args.out).write_text(section + "\n", encoding="utf-8")
    else:
        print(section)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
