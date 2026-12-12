#!/usr/bin/env python3
"""Verifies that documentation claims match actual build/code/workflow artifacts.

Prevents documentation drift (e.g. advertising dart2wasm/skwasm while building
with `--no-wasm-dry-run`, marking MatrixRTC group calls as fully implemented
without a native LiveKit SDK, broken local doc links, or unpinned GitHub Actions).

Usage:
  python3 scripts/check-claims.py
  python3 scripts/check-claims.py --require-pinned-actions
  python3 scripts/check-claims.py --self-test
"""

from __future__ import annotations

import argparse
import pathlib
import re
import sys

HEX_SHA40_RE = re.compile(r"^[0-9a-f]{40}$")
USES_RE = re.compile(r"^\s*-?\s*uses:\s*([^\s#]+)", re.MULTILINE)
MD_LINK_RE = re.compile(r"\[[^\]]+\]\(([^)]+)\)")


def check_web_wasm_claims(build_yml: str, readme: str, arch_doc: str) -> list[str]:
    errors: list[str] = []
    uses_js_fallback = "--no-wasm-dry-run" in build_yml and "flutter build web --wasm" not in build_yml
    if not uses_js_fallback:
        return errors

    for label, text in (("README.md", readme), ("docs/architecture.md", arch_doc)):
        if re.search(r"Web\s*\(Wasm\)", text, re.IGNORECASE):
            errors.append(
                f"{label}: advertises `Web (Wasm)` while build.yml builds with `--no-wasm-dry-run`"
            )
        if re.search(r"\bskwasm\b", text, re.IGNORECASE):
            errors.append(
                f"{label}: claims `skwasm` while build.yml builds with `--no-wasm-dry-run`"
            )
    return errors


def check_matrix_rtc_claims(pubspec: str, parity_doc: str, protocol_doc: str) -> list[str]:
    errors: list[str] = []
    has_native_livekit = bool(re.search(r"^\s+livekit_client:", pubspec, re.MULTILINE))
    if has_native_livekit:
        return errors

    for label, text in (
        ("docs/cinny-parity.md", parity_doc),
        ("docs/protocol-support.md", protocol_doc),
    ):
        for idx, line in enumerate(text.splitlines(), start=1):
            if ("MatrixRTC" in line or "MSC4143" in line) and "| ✅ |" in line:
                errors.append(
                    f"{label}:{idx}: marks MatrixRTC/MSC4143 as ✅ without native `livekit_client` dependency (must be 🟡)"
                )
    return errors


def check_latest_snapshot_claims(build_yml: str, readme: str) -> list[str]:
    errors: list[str] = []
    has_mutable_latest = "tag_name: latest" in build_yml
    if not has_mutable_latest and "/releases/tag/latest" in readme:
        errors.append(
            "README.md: links to `/releases/tag/latest` but build.yml no longer publishes a mutable `latest` snapshot"
        )
    return errors


def check_pinned_actions(workflow_text: str, label: str) -> list[str]:
    errors: list[str] = []
    for match in USES_RE.finditer(workflow_text):
        ref = match.group(1).strip()
        if ref.startswith("./") or ref.startswith("docker://"):
            continue
        if "@" not in ref:
            errors.append(f"{label}: action `{ref}` is missing a commit SHA pin")
            continue
        _, version = ref.rsplit("@", 1)
        if not HEX_SHA40_RE.match(version):
            errors.append(
                f"{label}: action `{ref}` must be pinned to a 40-char commit SHA (not `{version}`)"
            )
    return errors


def check_markdown_links(repo_root: pathlib.Path) -> list[str]:
    errors: list[str] = []
    md_files = [
        repo_root / "README.md",
        repo_root / "CONTRIBUTING.md",
        repo_root / "SECURITY.md",
        *sorted((repo_root / "docs").glob("*.md")),
    ]
    for md in md_files:
        if not md.exists():
            continue
        text = md.read_text(encoding="utf-8")
        for match in MD_LINK_RE.finditer(text):
            raw_target = match.group(1).strip()
            if (
                not raw_target
                or raw_target.startswith(("http://", "https://", "mailto:", "#"))
            ):
                continue
            path_only = raw_target.split("#", 1)[0]
            if not path_only:
                continue
            resolved = (md.parent / path_only).resolve()
            if not resolved.exists():
                rel = md.relative_to(repo_root)
                errors.append(f"{rel}: broken local link `{raw_target}`")
    return errors


def run_self_test() -> int:
    assert check_web_wasm_claims("flutter build web --no-wasm-dry-run", "Web (Wasm)", "") != []
    assert check_web_wasm_claims("flutter build web --no-wasm-dry-run", "uses skwasm", "") != []
    assert check_web_wasm_claims("flutter build web --no-wasm-dry-run", "Web CanvasKit", "") == []
    assert check_matrix_rtc_claims("dependencies:\n  matrix: ^19.0.0\n", "| MatrixRTC | ✅ |", "") != []
    assert check_matrix_rtc_claims("dependencies:\n  matrix: ^19.0.0\n", "| MatrixRTC | 🟡 |", "") == []
    assert check_pinned_actions("      - uses: actions/checkout@v7\n", "build.yml") != []
    assert (
        check_pinned_actions(
            "      - uses: actions/checkout@de0fac2e4500dabe0009e67214ff5f5447ce83dd # v7\n",
            "build.yml",
        )
        == []
    )
    print("check-claims: self-test passed")
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description="Verify doc claims against repo artifacts.")
    parser.add_argument("--root", default=".", help="Repository root path")
    parser.add_argument(
        "--require-pinned-actions",
        action="store_true",
        help="Fail if any workflow uses a non-SHA-pinned GitHub Action",
    )
    parser.add_argument("--self-test", action="store_true", help="Run internal unit self-tests")
    args = parser.parse_args()

    if args.self_test:
        return run_self_test()

    root = pathlib.Path(args.root).resolve()
    build_yml = (root / ".github/workflows/build.yml").read_text(encoding="utf-8")
    readme = (root / "README.md").read_text(encoding="utf-8")
    arch_doc = (root / "docs/architecture.md").read_text(encoding="utf-8")
    pubspec = (root / "app/pubspec.yaml").read_text(encoding="utf-8")
    parity_doc = (root / "docs/cinny-parity.md").read_text(encoding="utf-8")
    protocol_doc = (root / "docs/protocol-support.md").read_text(encoding="utf-8")

    errors: list[str] = []
    errors.extend(check_web_wasm_claims(build_yml, readme, arch_doc))
    errors.extend(check_matrix_rtc_claims(pubspec, parity_doc, protocol_doc))
    errors.extend(check_latest_snapshot_claims(build_yml, readme))
    errors.extend(check_markdown_links(root))
    if args.require_pinned_actions:
        for wf in sorted((root / ".github/workflows").glob("*.yml")):
            errors.extend(
                check_pinned_actions(
                    wf.read_text(encoding="utf-8"),
                    str(wf.relative_to(root)),
                )
            )

    if errors:
        print(f"ERROR: check-claims found {len(errors)} drift/integrity issue(s):", file=sys.stderr)
        for err in errors:
            print(f"  - {err}", file=sys.stderr)
        return 1

    print("check-claims: clean (docs, links, and build claims verified)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
